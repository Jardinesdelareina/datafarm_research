SHELL := /bin/bash
COMPOSE := docker compose -f compose/docker-compose.yml --env-file .env

PRIMARY_URL := postgresql://postgres:$${POSTGRES_PASSWORD:-postgres}@localhost:5000/exchange


define patroni_ctl
$$(for n in node1 node2 node3 node4; do \
  if docker exec exchange-$$n patronictl -c /etc/patroni/patroni.yml list >/dev/null 2>&1; then \
    echo exchange-$$n; break; \
  fi; \
done)
endef

define patroni_leader
$$(docker exec $(call patroni_ctl) patronictl -c /etc/patroni/patroni.yml list 2>/dev/null | awk '/Leader/ {print $$2; exit}')
endef


.PHONY: setup build init-perms up down etcd-reset reset psql pgb verify load logs stats \
        backup-now verify-backup restore-to-point drop-for-pitr \
        start-restore-check stop-restore-check \
        ha-status ha-failover ha-switchover ha-restart

