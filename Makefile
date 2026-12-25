.DEFAULT_GOAL := help

.PHONY: help up down restart dev logs backup update setup test restore backup-test security-scan maintenance k8s-deploy k8s-test

help:
	@echo "Self-Hosted Automation Stack"
	@echo ""
	@echo "Usage: make <target>"
	@echo ""
	@echo "  setup          Interactive first-run setup (writes .env, starts stack)"
	@echo "  up             Start the production stack"
	@echo "  down           Stop and remove containers"
	@echo "  restart        Restart all services"
	@echo "  dev            Start in dev mode (direct ports, no Caddy)"
	@echo "  logs           Follow logs for all services"
	@echo "  backup         Back up all volumes to ./backups/"
	@echo "  update         Pull latest images and redeploy"
	@echo "  test           Boot the dev stack and verify health endpoints respond"
	@echo "  restore        Restore from a backup: make restore TIMESTAMP=20260823_140000"
	@echo "  backup-test    Full backup -> destroy -> restore -> verify drill (needs a running stack)"
	@echo "  security-scan  Scan the pinned images with the Trivy CLI (must be installed locally)"
	@echo "  maintenance    Prune dangling Docker images/build cache and print health summary"
	@echo "  k8s-deploy     Deploy to the current kubectl context and wait for readiness"
	@echo "  k8s-test       Check both health endpoints through Caddy on Kubernetes"

setup:
	bash scripts/setup.sh

up:
	docker compose up -d

down:
	docker compose down

restart:
	docker compose restart

dev:
	docker compose -f docker-compose.yml -f docker-compose.dev.yml up

logs:
	docker compose logs -f

backup:
	bash scripts/backup.sh

update:
	bash scripts/update.sh

test:
	docker compose -f docker-compose.yml -f docker-compose.dev.yml up -d
	bash scripts/wait-for-healthy.sh postgres n8n baserow
	curl -sf http://localhost:5678/healthz && echo "n8n: healthy"
	curl -sf http://localhost:8080/api/_health/ && echo "baserow: healthy"

restore:
	bash scripts/restore.sh $(TIMESTAMP)

backup-test:
	bash scripts/backup-drill.sh

security-scan:
	@for img in $$(docker compose config --images 2>/dev/null | sort -u); do \
		echo "--- $$img ---"; \
		trivy image --severity CRITICAL,HIGH --ignore-unfixed "$$img"; \
	done

maintenance:
	bash scripts/maintenance.sh

# The Secret is generated on the first deploy only: a new N8N_ENCRYPTION_KEY
# would make every stored n8n credential unreadable.
k8s-deploy:
	kubectl apply -f k8s/namespace.yaml
	@kubectl -n automation-stack get secret stack-secrets >/dev/null 2>&1 || \
		printf 'POSTGRES_PASSWORD=%s\nN8N_ENCRYPTION_KEY=%s\nN8N_RUNNERS_AUTH_TOKEN=%s\nBASEROW_SECRET_KEY=%s\n' \
			"$$(openssl rand -hex 32)" "$$(openssl rand -hex 32)" "$$(openssl rand -hex 32)" "$$(openssl rand -hex 32)" \
		| kubectl -n automation-stack create secret generic stack-secrets --from-env-file=/dev/stdin
	kubectl apply -k .
	kubectl -n automation-stack rollout status statefulset/postgres --timeout=5m
	@for d in n8n task-runners caddy baserow; do \
		kubectl -n automation-stack rollout status deployment/$$d --timeout=20m || exit 1; \
	done

k8s-test:
	@kubectl -n automation-stack port-forward service/caddy 8443:443 >/dev/null & pid=$$!; \
	trap 'kill $$pid' EXIT; \
	for url in n8n.localhost:8443/healthz baserow.localhost:8443/api/_health/; do \
		curl -ksSf --retry 30 --retry-delay 2 --retry-all-errors \
			--resolve "$${url%%/*}:127.0.0.1" "https://$$url" -o /dev/null -w "%{http_code} %{url_effective}\n" || exit 1; \
	done
