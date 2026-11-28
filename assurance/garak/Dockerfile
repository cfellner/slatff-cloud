# garak, NVIDIA's open-source LLM vulnerability scanner, for scripts/mac-garak.sh (experimental).
# Large image: garak pulls in PyTorch. Built once, then reused.
FROM python:3.12-slim
ARG GARAK_VERSION=
RUN pip install --no-cache-dir "garak${GARAK_VERSION:+==$GARAK_VERSION}"
ENV XDG_DATA_HOME=/out
ENTRYPOINT ["python", "-m", "garak"]
