import requests
from flask import Blueprint, current_app, flash, redirect, render_template, request, session, url_for

web = Blueprint("web", __name__)


def api_request(method, path, **kwargs):
    headers = kwargs.pop("headers", {})
    token = session.get("access_token")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    try:
        response = requests.request(
            method,
            current_app.config["BACKEND_URL"] + path,
            headers=headers,
            timeout=5,
            **kwargs,
        )
        return response
    except requests.RequestException:
        current_app.logger.exception("Backend request failed")
        return None


@web.get("/")
def index():
    response = api_request("GET", "/api/items")
    if response is None:
        flash("The product service is temporarily unavailable.", "error")
        return render_template("index.html", items=[])
    if not response.ok:
        current_app.logger.error("Backend returned %s while listing items", response.status_code)
        flash("Products could not be loaded.", "error")
        return render_template("index.html", items=[])
    return render_template("index.html", items=response.json().get("items", []))


@web.route("/register", methods=["GET", "POST"])
def register():
    if request.method == "POST":
        response = api_request(
            "POST",
            "/api/auth/register",
            json={"email": request.form.get("email", ""), "password": request.form.get("password", "")},
        )
        if response is None:
            flash("Registration service is temporarily unavailable.", "error")
        elif response.status_code == 201:
            flash("Account created. You can now sign in.", "success")
            return redirect(url_for("web.login"))
        else:
            flash(response.json().get("error", "Registration failed."), "error")
    return render_template("register.html")


@web.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        response = api_request(
            "POST",
            "/api/auth/login",
            json={"email": request.form.get("email", ""), "password": request.form.get("password", "")},
        )
        if response is None:
            flash("Login service is temporarily unavailable.", "error")
        elif response.ok:
            session.clear()
            session["access_token"] = response.json()["access_token"]
            return redirect(url_for("web.index"))
        else:
            flash(response.json().get("error", "Sign-in failed."), "error")
    return render_template("login.html")


@web.post("/logout")
def logout():
    session.clear()
    return redirect(url_for("web.index"))


@web.post("/orders")
def place_order():
    if not session.get("access_token"):
        flash("Sign in before placing an order.", "error")
        return redirect(url_for("web.login"))
    try:
        item_id = int(request.form.get("item_id", ""))
    except ValueError:
        flash("Invalid product.", "error")
        return redirect(url_for("web.index"))
    response = api_request("POST", "/api/orders", json={"items": [{"item_id": item_id, "quantity": 1}]})
    if response is None:
        flash("Order service is temporarily unavailable.", "error")
    elif response.status_code == 201:
        flash("Your order has been placed.", "success")
    else:
        flash(response.json().get("error", "Order could not be placed."), "error")
    return redirect(url_for("web.index"))


@web.get("/orders")
def orders():
    if not session.get("access_token"):
        return redirect(url_for("web.login"))
    response = api_request("GET", "/api/orders")
    if response is None or not response.ok:
        flash("Orders could not be loaded.", "error")
        order_list = []
    else:
        order_list = response.json().get("orders", [])
    return render_template("orders.html", orders=order_list)
