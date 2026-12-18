FROM python:3.13-slim-bookworm
WORKDIR /app
# Залежності окремим шаром: кешуються, поки не змінився requirements.txt
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY main.py .
RUN useradd --uid 10001 --no-create-home appuser
USER appuser
EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]
