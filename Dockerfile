ARG BASE_IMAGE
FROM ${BASE_IMAGE}
ARG EXTRA_PACKAGES=""
RUN if [ -n "$EXTRA_PACKAGES" ]; then python -m pip install --no-cache-dir $EXTRA_PACKAGES; fi
COPY dsh-boot.sh /opt/dsh/bin/dsh-boot.sh
