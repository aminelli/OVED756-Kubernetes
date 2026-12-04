import getpass
import re

import click
from flask.cli import with_appcontext
from sqlalchemy.exc import IntegrityError

from . import db
from .models import User


@click.command("create-admin")
@click.option("--email", prompt=True)
@with_appcontext
def create_admin(email):
    email = email.strip().lower()
    if not re.fullmatch(r"[^@\s]+@[^@\s]+\.[^@\s]+", email):
        raise click.ClickException("Enter a valid email address.")
    password = getpass.getpass("Admin password (minimum 12 characters): ")
    if len(password) < 12:
        raise click.ClickException("Password must contain at least 12 characters.")
    user = User(email=email, role="admin")
    user.set_password(password)
    db.session.add(user)
    try:
        db.session.commit()
    except IntegrityError as exc:
        db.session.rollback()
        raise click.ClickException("That email address already exists.") from exc
    click.echo(f"Administrator account created: {email}")
