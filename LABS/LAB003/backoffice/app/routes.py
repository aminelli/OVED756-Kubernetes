import requests
from flask import Blueprint, abort, current_app, flash, redirect, render_template, request, session, url_for

admin = Blueprint("admin", __name__)


def api_request(method, path, token=None, **kwargs):
    headers = kwargs.pop("headers", {})
    if token:
        headers["Authorization"] = f"Bearer {token}"
    try:
        return requests.request(
            method, current_app.config["BACKEND_URL"] + path, headers=headers, timeout=5, **kwargs
        )
    except requests.RequestException:
        current_app.logger.exception("Backend request failed")
        abort(503, description="The backend service is unavailable.")


def require_success(response):
    if response.status_code in (401, 403):
        session.clear()
        return redirect(url_for("admin.login"))
    if not response.ok:
        current_app.logger.error("Backend returned %s for %s", response.status_code, request.path)
        abort(502, description="The backend could not complete the request.")
    return None


@admin.before_request
def require_admin():
    if request.endpoint == "admin.login":
        return None
    token = session.get("access_token")
    if not token:
        return redirect(url_for("admin.login"))
    response = api_request("GET", "/api/admin/me", token=token)
    return require_success(response)


@admin.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        response = api_request(
            "POST",
            "/api/auth/login",
            json={"email": request.form.get("email", ""), "password": request.form.get("password", "")},
        )
        if response.status_code == 401:
            flash("Invalid email or password.", "error")
        elif not response.ok:
            current_app.logger.error("Backend login returned %s", response.status_code)
            abort(502, description="The backend could not complete the request.")
        else:
            token = response.json().get("access_token")
            if not isinstance(token, str) or not token:
                abort(502, description="The backend returned an invalid login response.")
            check = api_request("GET", "/api/admin/me", token=token)
            if check.status_code in (401, 403):
                session.clear()
                flash("Administrator access is required.", "error")
            elif not check.ok:
                current_app.logger.error("Backend authorization returned %s", check.status_code)
                abort(502, description="The backend could not verify administrator access.")
            else:
                session.clear()
                session["access_token"] = token
                return redirect(url_for("admin.items"))
    return render_template("login.html")


@admin.post("/logout")
def logout():
    session.clear()
    return redirect(url_for("admin.login"))


@admin.get("/")
def index():
    return redirect(url_for("admin.items"))


@admin.get("/items")
def items():
    response = api_request("GET", "/api/admin/items", token=session["access_token"])
    failure = require_success(response)
    if failure:
        return failure
    return render_template("items.html", items=response.json()["items"])


@admin.route("/items/new", methods=["GET", "POST"])
@admin.route("/items/<int:item_id>/edit", methods=["GET", "POST"])
def edit_item(item_id=None):
    item = None
    if item_id is not None:
        response = api_request("GET", f"/api/admin/items/{item_id}", token=session["access_token"])
        if response.status_code == 404:
            abort(404)
        failure = require_success(response)
        if failure:
            return failure
        item = response.json()
    if request.method == "POST":
        try:
            stock = int(request.form.get("stock", ""))
        except ValueError:
            flash("Stock must be a non-negative integer.", "error")
            return render_template("item_form.html", item=item, values=request.form), 400
        payload = {
            "name": request.form.get("name", ""),
            "description": request.form.get("description", ""),
            "price": request.form.get("price", ""),
            "stock": stock,
        }
        if item_id is not None:
            payload["is_active"] = request.form.get("is_active") == "on"
        response = api_request(
            "PATCH" if item_id is not None else "POST",
            f"/api/items/{item_id}" if item_id is not None else "/api/items",
            token=session["access_token"],
            json=payload,
        )
        if response.status_code == 400:
            try:
                message = response.json().get("error", "Invalid product data.")
            except ValueError:
                current_app.logger.error("Backend returned invalid JSON for product validation")
                abort(502, description="The backend returned an invalid response.")
            flash(message, "error")
            return render_template("item_form.html", item=item, values=request.form), 400
        failure = require_success(response)
        if failure:
            return failure
        flash("Product saved.", "success")
        return redirect(url_for("admin.items"))
    return render_template("item_form.html", item=item, values=item or {})


@admin.get("/users")
def users():
    response = api_request("GET", "/api/admin/users", token=session["access_token"])
    failure = require_success(response)
    if failure:
        return failure
    return render_template("users.html", users=response.json()["users"])


@admin.get("/orders")
def orders():
    response = api_request("GET", "/api/admin/orders", token=session["access_token"])
    failure = require_success(response)
    if failure:
        return failure
    return render_template("orders.html", orders=response.json()["orders"])
