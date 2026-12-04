def register(client, email="buyer@example.test", password="correct-horse-42"):
    return client.post("/api/auth/register", json={"email": email, "password": password})


def login(client, email="buyer@example.test", password="correct-horse-42"):
    response = client.post("/api/auth/login", json={"email": email, "password": password})
    return response.json["access_token"]


def test_registration_rejects_short_password(backend_client):
    response = register(backend_client, password="short")

    assert response.status_code == 400
    assert "12 characters" in response.json["error"]


def test_order_uses_database_price_and_decrements_stock(backend_client):
    assert register(backend_client).status_code == 201
    token = login(backend_client)
    response = backend_client.post(
        "/api/orders",
        json={"items": [{"item_id": 1, "quantity": 2}]},
        headers={"Authorization": f"Bearer {token}"},
    )

    assert response.status_code == 201
    assert response.json["total"] == "20.00"
    assert backend_client.get("/api/items").json["items"][0]["stock"] == 1


def test_customer_cannot_create_catalog_item(backend_client):
    assert register(backend_client).status_code == 201
    token = login(backend_client)
    response = backend_client.post(
        "/api/items",
        json={"name": "Unauthorized", "price": 0.01, "stock": 1},
        headers={"Authorization": f"Bearer {token}"},
    )

    assert response.status_code == 403


def test_order_rejects_insufficient_stock_without_partial_change(backend_client):
    assert register(backend_client).status_code == 201
    token = login(backend_client)
    response = backend_client.post(
        "/api/orders",
        json={"items": [{"item_id": 1, "quantity": 4}]},
        headers={"Authorization": f"Bearer {token}"},
    )

    assert response.status_code == 409
    assert backend_client.get("/api/items").json["items"][0]["stock"] == 3


def test_order_list_is_scoped_to_authenticated_customer(backend_client):
    register(backend_client)
    buyer_token = login(backend_client)
    backend_client.post(
        "/api/orders",
        json={"items": [{"item_id": 1, "quantity": 1}]},
        headers={"Authorization": f"Bearer {buyer_token}"},
    )
    register(backend_client, email="other@example.test")
    other_token = login(backend_client, email="other@example.test")

    response = backend_client.get(
        "/api/orders",
        headers={"Authorization": f"Bearer {other_token}"},
    )

    assert response.status_code == 200
    assert response.json["orders"] == []


def test_admin_views_require_current_admin_role_and_include_inactive_items(backend_app, backend_client):
    with backend_app.app_context():
        admin = User(email="admin@example.test", role="admin")
        admin.set_password("correct-horse-42")
        db.session.add_all([admin, Item(name="Inactive", description="", price=1, stock=0, is_active=False)])
        db.session.commit()
    register(backend_client)
    customer_token = login(backend_client)
    admin_token = login(backend_client, email="admin@example.test")
    for path in ("/api/admin/me", "/api/admin/items", "/api/admin/users", "/api/admin/orders"):
        assert backend_client.get(path).status_code == 401
        assert backend_client.get(path, headers={"Authorization": f"Bearer {customer_token}"}).status_code == 403
        assert backend_client.get(path, headers={"Authorization": f"Bearer {admin_token}"}).status_code == 200
    response = backend_client.get("/api/admin/items", headers={"Authorization": f"Bearer {admin_token}"})
    assert any(item["name"] == "Inactive" and not item["is_active"] for item in response.json["items"])
    users = backend_client.get("/api/admin/users", headers={"Authorization": f"Bearer {admin_token}"}).json["users"]
    assert len(users) == 2 and all("password_hash" not in user for user in users)

    with backend_app.app_context():
        admin = db.session.execute(db.select(User).where(User.email == "admin@example.test")).scalar_one()
        admin.role = "customer"
        db.session.commit()
    headers = {"Authorization": f"Bearer {admin_token}"}
    assert backend_client.get("/api/admin/users", headers=headers).status_code == 403
    assert backend_client.patch("/api/items/1", json={"stock": 1}, headers=headers).status_code == 403


def test_admin_can_read_other_customers_orders(backend_app, backend_client):
    with backend_app.app_context():
        admin = User(email="admin@example.test", role="admin")
        admin.set_password("correct-horse-42")
        db.session.add(admin)
        db.session.commit()
    register(backend_client)
    buyer_token = login(backend_client)
    backend_client.post(
        "/api/orders",
        json={"items": [{"item_id": 1, "quantity": 1}]},
        headers={"Authorization": f"Bearer {buyer_token}"},
    )
    token = login(backend_client, email="admin@example.test")
    response = backend_client.get("/api/admin/orders", headers={"Authorization": f"Bearer {token}"})
    assert response.status_code == 200
    assert len(response.json["orders"]) == 1
    assert response.json["orders"][0]["user_email"] == "buyer@example.test"
from backend.app import db
from backend.app.models import Item, User


