import re
from decimal import Decimal, InvalidOperation
from functools import wraps

from flask import Blueprint, jsonify, request
from flask_jwt_extended import create_access_token, get_jwt, get_jwt_identity, jwt_required
from sqlalchemy import select
from sqlalchemy.exc import IntegrityError

from . import db
from .models import Item, Order, OrderItem, User, money

api = Blueprint("api", __name__)
EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")


def error(message, status):
    return jsonify(error=message), status


def valid_json():
    body = request.get_json(silent=True)
    return body if isinstance(body, dict) else None


def item_json(item):
    return {
        "id": item.id,
        "name": item.name,
        "description": item.description,
        "price": money(item.price),
        "stock": item.stock,
    }


def admin_item_json(item):
    return {**item_json(item), "is_active": item.is_active}


def admin_required(fn):
    @wraps(fn)
    @jwt_required()
    def wrapped(*args, **kwargs):
        identity = get_jwt_identity()
        if not isinstance(identity, str) or not identity.isdigit():
            return error("Invalid user identity", 401)
        user = db.session.get(User, int(identity))
        if user is None or user.role != "admin" or get_jwt().get("role") != "admin":
            return error("Administrator role required", 403)
        return fn(*args, **kwargs)

    return wrapped


def order_json(order):
    return {
        "id": order.id,
        "status": order.status,
        "total": money(order.total),
        "created_at": order.created_at.isoformat(),
        "items": [
            {
                "item_id": line.item_id,
                "name": line.item_name,
                "quantity": line.quantity,
                "unit_price": money(line.unit_price),
            }
            for line in order.lines
        ],
    }


def parse_price(value):
    try:
        price = Decimal(str(value))
        rounded = price.quantize(Decimal("0.01"))
    except (InvalidOperation, TypeError, ValueError):
        return None
    if not price.is_finite() or price < 0 or price > Decimal("99999999.99") or rounded != price:
        return None
    return rounded


@api.post("/auth/register")
def register():
    body = valid_json()
    if body is None:
        return error("A JSON object is required", 400)
    email = body.get("email")
    password = body.get("password")
    if not isinstance(email, str) or len(email.strip()) > 254 or not EMAIL_RE.fullmatch(email.strip()):
        return error("A valid email address is required", 400)
    if not isinstance(password, str) or len(password) < 12:
        return error("Password must contain at least 12 characters", 400)

    user = User(email=email.strip().lower())
    user.set_password(password)
    db.session.add(user)
    try:
        db.session.commit()
    except IntegrityError:
        db.session.rollback()
        return error("An account with this email already exists", 409)
    return jsonify(id=user.id, email=user.email), 201


@api.post("/auth/login")
def login():
    body = valid_json()
    if body is None:
        return error("A JSON object is required", 400)
    email = body.get("email")
    password = body.get("password")
    if not isinstance(email, str) or not isinstance(password, str):
        return error("Email and password are required", 400)
    user = db.session.execute(
        select(User).where(User.email == email.strip().lower())
    ).scalar_one_or_none()
    if user is None or not user.check_password(password):
        return error("Invalid email or password", 401)
    token = create_access_token(
        identity=str(user.id),
        additional_claims={"role": user.role},
    )
    return jsonify(access_token=token, token_type="Bearer")


@api.get("/items")
def list_items():
    items = db.session.execute(
        select(Item).where(Item.is_active.is_(True)).order_by(Item.id)
    ).scalars()
    return jsonify(items=[item_json(item) for item in items])


@api.post("/items")
@admin_required
def create_item():
    body = valid_json()
    if body is None:
        return error("A JSON object is required", 400)
    name, description = body.get("name"), body.get("description", "")
    price = parse_price(body.get("price"))
    stock = body.get("stock")
    if not isinstance(name, str) or not name.strip() or len(name.strip()) > 120:
        return error("Name must contain 1 to 120 characters", 400)
    if (
        not isinstance(description, str)
        or price is None
        or type(stock) is not int
        or stock < 0
        or stock > 2147483647
    ):
        return error("Description, price or stock is invalid", 400)
    item = Item(
        name=name.strip(),
        description=description,
        price=price,
        stock=stock,
    )
    db.session.add(item)
    db.session.commit()
    return jsonify(item_json(item)), 201


@api.patch("/items/<int:item_id>")
@admin_required
def update_item(item_id):
    body = valid_json()
    if body is None:
        return error("A JSON object is required", 400)
    item = db.session.get(Item, item_id)
    if item is None:
        return error("Item not found", 404)
    if "name" in body:
        if not isinstance(body["name"], str) or not body["name"].strip() or len(body["name"].strip()) > 120:
            return error("Name must contain 1 to 120 characters", 400)
        item.name = body["name"].strip()
    if "description" in body:
        if not isinstance(body["description"], str):
            return error("Description must be a string", 400)
        item.description = body["description"]
    if "price" in body:
        price = parse_price(body["price"])
        if price is None:
            return error("Price must be a non-negative amount with at most two decimal places", 400)
        item.price = price
    if "stock" in body:
        stock = body["stock"]
        if type(stock) is not int or stock < 0 or stock > 2147483647:
            return error("Stock must be a non-negative integer", 400)
        item.stock = stock
    if "is_active" in body:
        if not isinstance(body["is_active"], bool):
            return error("is_active must be a boolean", 400)
        item.is_active = body["is_active"]
    db.session.commit()
    return jsonify(item_json(item))


@api.get("/admin/me")
@admin_required
def admin_me():
    user = db.session.get(User, int(get_jwt_identity()))
    return jsonify(id=user.id, email=user.email, role=user.role)


@api.get("/admin/items")
@admin_required
def admin_items():
    items = db.session.execute(select(Item).order_by(Item.id)).scalars()
    return jsonify(items=[admin_item_json(item) for item in items])


@api.get("/admin/items/<int:item_id>")
@admin_required
def admin_item(item_id):
    item = db.session.get(Item, item_id)
    if item is None:
        return error("Item not found", 404)
    return jsonify(admin_item_json(item))


@api.get("/admin/users")
@admin_required
def admin_users():
    users = db.session.execute(select(User).order_by(User.id)).scalars()
    return jsonify(users=[
        {"id": user.id, "email": user.email, "role": user.role, "created_at": user.created_at.isoformat()}
        for user in users
    ])


@api.get("/admin/orders")
@admin_required
def admin_orders():
    orders = db.session.execute(select(Order).order_by(Order.created_at.desc(), Order.id.desc())).scalars()
    return jsonify(orders=[
        {**order_json(order), "user_id": order.user_id, "user_email": order.user.email}
        for order in orders
    ])


@api.post("/orders")
@jwt_required()
def create_order():
    body = valid_json()
    if (
        body is None
        or not isinstance(body.get("items"), list)
        or not body["items"]
        or len(body["items"]) > 50
    ):
        return error("A non-empty items array is required", 400)
    quantities = {}
    for line in body["items"]:
        if not isinstance(line, dict) or type(line.get("item_id")) is not int or type(line.get("quantity")) is not int:
            return error("Each item requires integer item_id and quantity fields", 400)
        if line["item_id"] < 1 or line["quantity"] < 1 or line["quantity"] > 10000:
            return error("Item IDs and quantities are outside the supported range", 400)
        quantities[line["item_id"]] = quantities.get(line["item_id"], 0) + line["quantity"]
        if quantities[line["item_id"]] > 10000:
            return error("Item quantity exceeds the supported range", 400)

    items = db.session.execute(
        select(Item)
        .where(Item.id.in_(quantities), Item.is_active.is_(True))
        .order_by(Item.id)
        .with_for_update()
    ).scalars().all()
    if len(items) != len(quantities):
        db.session.rollback()
        return error("One or more items are unavailable", 400)
    for item in items:
        if item.stock < quantities[item.id]:
            db.session.rollback()
            return error(f"Insufficient stock for item {item.id}", 409)

    total = sum((item.price * quantities[item.id] for item in items), Decimal("0.00"))
    if total > Decimal("99999999.99"):
        db.session.rollback()
        return error("Order total exceeds the supported limit", 400)
    order = Order(user_id=int(get_jwt_identity()), total=total, status="placed")
    for item in items:
        quantity = quantities[item.id]
        item.stock -= quantity
        order.lines.append(
            OrderItem(
                item_id=item.id,
                item_name=item.name,
                quantity=quantity,
                unit_price=item.price,
            )
        )
    db.session.add(order)
    db.session.commit()
    return jsonify(order_json(order)), 201


@api.get("/orders")
@jwt_required()
def list_orders():
    orders = db.session.execute(
        select(Order)
        .where(Order.user_id == int(get_jwt_identity()))
        .order_by(Order.created_at.desc())
    ).scalars()
    return jsonify(orders=[order_json(order) for order in orders])
