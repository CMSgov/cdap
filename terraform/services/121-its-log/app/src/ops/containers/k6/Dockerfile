FROM grafana/k6:1.8.3

WORKDIR /scripts
COPY --chown=k6:k6 src/ops/containers/k6/scripts /scripts

USER k6
# CMD [ "/usr/bin/k6", "run", "10k.js" ]
