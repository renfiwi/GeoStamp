FROM python:3.13-slim

WORKDIR /srv/geostemp
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1

COPY backend/requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY backend/app ./app
COPY backend/tests ./tests
COPY backend/schema.sql ./
COPY fixtures/walk_with_gap.json ./fixtures/walk_with_gap.json
COPY fixtures/stage2/mixed.json fixtures/stage2/labels.json ./fixtures/stage2/

CMD ["python", "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
