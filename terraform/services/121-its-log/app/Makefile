.PHONY: build test stress
CONTAINER_CMD ?= $(shell command -v podman 2> /dev/null || echo docker)

prep-local:
	mkdir -p ${HOME}/.its-log/data
	mkdir -p ${HOME}/.its-log/archive
	mkdir -p ${HOME}/.its-log/export
	mkdir -p ${HOME}/.its-log/coverage

# Changes to go.mod should always happen locally, and undergo review.
# Never run `go mod tidy` as part of a build process.
build: prep-local
	cd src/api ; \
		go build \
		-o its-log .

test: prep-local
	cd src/api ; go test ./...

#cd src/api ; go tool cover -html=coverage.out
coverage: prep-local
	cd src/api ; go test ./... -coverprofile="${HOME}/.its-log/coverage/coverage.out" -json > "${HOME}/.its-log/coverage/report.json"

container-builder: prep-local
	$(CONTAINER_CMD) build --target="builder" -t itslog-api:builder -f Dockerfile --load .

container-api: prep-local
	$(CONTAINER_CMD) build -t itslog-api:latest -f Dockerfile --load .

e2e-reqs:
	cd src/ops/containers/e2e ; $(CONTAINER_CMD) build -t itslog:reqs -f Dockerfile.generate_reqs .
	cd src/ops/containers/e2e ; echo ${PWD} ; $(CONTAINER_CMD) run -v ${PWD}/src/ops/containers/e2e:/reqs -t itslog:reqs

container-e2e: prep-local e2e-reqs
	$(CONTAINER_CMD) build -t itslog-e2e:latest -f src/ops/containers/e2e/Dockerfile --load .

container-k6: prep-local
	$(CONTAINER_CMD) build -t itslog-k6 -f src/ops/containers/k6/Dockerfile --load .

e2e: container-api container-e2e
	$(CONTAINER_CMD) compose \
	-f src/ops/containers/docker-compose-e2e.yaml \
	up \
	--abort-on-container-exit

bruno: container-api
	$(CONTAINER_CMD) compose \
	-f src/ops/containers/docker-compose-bruno.yaml \
	up \
	--abort-on-container-exit

k6: container-api container-k6
	$(CONTAINER_CMD) compose \
	-f src/ops/containers/docker-compose-k6.yaml \
	up \
	--no-attach itslog \
	--abort-on-container-exit

run: container-api
	$(CONTAINER_CMD) compose \
	-f src/ops/containers/docker-compose.yaml \
	up \
	--abort-on-container-exit

debug: prep-local
	cd src/api && \
	ITSLOG_SERVE_HOST="localhost" \
	ITSLOG_SERVE_PORT="8888" \
	ITSLOG_APIKEY_PUPPERLOG="{\"app_id\": \"pupper\", \"key_id\": \"pup_logging\", \"permission\": \"log\", \"key\": \"1234567890123456123456789012345612345678901234561234567890123456\"}" \
	ITSLOG_APIKEY_PUPPERADMIN="{\"app_id\": \"pupper\", \"key_id\": \"pup_admin\", \"permission\": \"admin\", \"key\": \"abcdefghabcdefghabcdefghabcdefghabcdefghabcdefghabcdefghabcdefgh\"}" \
	ITSLOG_BUFFER_FLUSHWAITSEC="1" \
	ITSLOG_BUFFER_LENGTH="2000" \
	ITSLOG_GINMODE="debug" \
	ITSLOG_ZAPMODE="debug" \
	ITSLOG_HASH_SEED="42" \
	ITSLOG_PROXIES_TRUSTED="TBD" \
	ITSLOG_STORAGE_PATH="${HOME}/.its-log/data" \
	ITSLOG_ARCHIVE_PATH="${HOME}/.its-log/archive" \
	ITSLOG_EXPORT_PATH="${HOME}/.its-log/export" \
	dlv debug -- serve

bruno-local:
	cd test/bruno && bru run --sandbox='developer' --delay 1200

prune:
	$(CONTAINER_CMD) system prune -a -f --volumes
	$(CONTAINER_CMD) rm -f $(podman ps -a --storage -q)