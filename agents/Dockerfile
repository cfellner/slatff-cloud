# Demo agent in its own container (docs/AGENT-SANDBOX.md). Python standard library only.
FROM python:3.13-slim
RUN useradd --uid 10001 --create-home --home-dir /home/agent agent \
 && install -d -m 700 -o agent -g agent /home/agent/.config/slatff-agent
WORKDIR /app
COPY agent.py sandbox_check.py /app/
USER 10001:10001
ENV HOME=/home/agent PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1
ENTRYPOINT ["python3", "/app/agent.py"]
