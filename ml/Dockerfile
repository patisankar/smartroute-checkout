FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt ./
RUN --mount=type=cache,target=/root/.cache/pip pip install -r requirements.txt
COPY . .
RUN python generate_data.py && python train_model.py
EXPOSE 8000
CMD ["./start.sh"]
