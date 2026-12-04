FROM python:3.12.8-slim-bookworm

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    METRICS_ENABLED=true

WORKDIR /app
COPY requirements-app.txt /app/requirements-app.txt
RUN pip install --no-cache-dir --requirement /app/requirements-app.txt \
    && groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --no-create-home app

COPY backoffice/app /app/app
COPY monitoring/instrumentation.py /app/monitoring/instrumentation.py
USER 10001:10001
EXPOSE 5001 9100
CMD ["flask", "--app", "app:create_app", "run", "--host=0.0.0.0", "--port=5001"]
