#!/usr/bin/env bash
# migrate-rds.sh가 homeserver로 전송하여 root로 실행한다.
set -euo pipefail

input_dir=$1
mode=$2
target=buyeoon_rehearsal
if [[ "${mode}" == cutover ]]; then
    target=buyeoon_incoming
fi

pod() {
    k3s kubectl -n buyeoon exec -i postgres-0 -- "$@"
}

cleanup() {
    local status=$?
    pod rm -f /tmp/rds.dump /tmp/rds.list </dev/null || true
    if [[ ${status} -ne 0 && "${mode}" == cutover ]]; then
        echo "전환에 실패하여 k3s 앱을 중지합니다." >&2
        k3s kubectl -n buyeoon scale deployment/app --replicas=0
    fi
}
trap cleanup EXIT

if [[ "${mode}" == cutover ]]; then
    echo "== k3s 앱 중지"
    k3s kubectl -n buyeoon scale deployment/app --replicas=0
    k3s kubectl -n buyeoon wait --for=delete pod -l app=app --timeout=90s
fi

SECONDS=0
pod sh -c 'umask 077; cat >/tmp/rds.dump' <"${input_dir}/rds.dump"
expected=$(sha256sum <"${input_dir}/rds.dump")
actual=$(pod sh -c 'sha256sum </tmp/rds.dump' </dev/null)
if [[ "${expected}" != "${actual}" ]]; then
    echo "Pod로 복사한 덤프가 원본과 다릅니다." >&2
    exit 1
fi

pod env TARGET="${target}" bash -euo pipefail <<'POD'
extensions=$(pg_restore --list /tmp/rds.dump | sed -n 's/^[0-9]*; [0-9]* [0-9]* EXTENSION - \([^ ]*\).*/\1/p')
for extension in ${extensions}; do
    if [[ "${extension}" != postgis ]]; then
        echo "k3s에 준비되지 않은 확장입니다: ${extension}" >&2
        exit 1
    fi
done

psql -X -U postgres -v ON_ERROR_STOP=1 -v target="${TARGET}" -q <<'SQL'
SET client_min_messages = warning;
DROP DATABASE IF EXISTS :target WITH (FORCE);
CREATE DATABASE :target OWNER buyeoon_app;
\connect :target
CREATE EXTENSION postgis;
SQL

# 확장은 관리자 계정으로 미리 설치했으므로 제외하고, 나머지는 앱 계정의 소유로 복원한다.
pg_restore --list /tmp/rds.dump \
    | grep -vE '^[0-9]+; [0-9]+ [0-9]+ (EXTENSION - |COMMENT - EXTENSION |TABLE DATA public spatial_ref_sys )' \
    >/tmp/rds.list
pg_restore -U buyeoon_app -d "${TARGET}" --no-owner --no-privileges --exit-on-error \
    --use-list=/tmp/rds.list /tmp/rds.dump
psql -X -U buyeoon_app -d "${TARGET}" -v ON_ERROR_STOP=1 -qc 'SET client_min_messages = error; ANALYZE;'
POD
echo "복원 ${SECONDS}초"

pod psql -X -U buyeoon_app -d "${target}" -v ON_ERROR_STOP=1 -Atq \
    <"${input_dir}/database-summary.sql" >"${input_dir}/k3s.summary"
echo "== 요약"
cat "${input_dir}/k3s.summary"
echo "== RDS(<)와 k3s(>)의 차이"
if diff "${input_dir}/rds.summary" "${input_dir}/k3s.summary"; then
    echo "차이 없음"
fi

if [[ "${mode}" == cutover ]]; then
    # AWS 앱을 중지한 상태에서 덤프했으므로 행 수가 모두 같아야 한다.
    if ! diff <(grep '^rows ' "${input_dir}/rds.summary") <(grep '^rows ' "${input_dir}/k3s.summary") >/dev/null; then
        echo "행 수가 달라 DB를 교체하지 않습니다." >&2
        exit 1
    fi

    previous=buyeoon_before_$(date -u +%Y%m%d%H%M%S)
    echo "== DB 교체 (기존 DB는 ${previous}로 보존)"
    pod psql -X -U postgres -v ON_ERROR_STOP=1 -v previous="${previous}" -q <<'SQL'
SELECT count(pg_terminate_backend(pid)) AS terminated FROM pg_stat_activity WHERE datname = 'buyeoon';
BEGIN;
ALTER DATABASE buyeoon RENAME TO :previous;
ALTER DATABASE buyeoon_incoming RENAME TO buyeoon;
COMMIT;
SQL

    echo "== k3s 앱 시작"
    k3s kubectl apply -f "${input_dir}/app.yaml"
    k3s kubectl -n buyeoon scale deployment/app --replicas=1
    k3s kubectl -n buyeoon rollout status deployment/app --timeout=3m
fi
