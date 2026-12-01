FROM python:3.12-slim
RUN pip install --no-cache-dir boto3 awscli
WORKDIR /app
COPY *.py ./
ENV PYTHONUNBUFFERED=1
