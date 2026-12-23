#!/usr/bin/env bash
# RDS 운영 DB를 덤프하여 k3s PostgreSQL에 복원한다. RDS의 데이터는 변경하지 않는다.
# 사용법: AWS_PROFILE=<프로필> scripts/k3s/migrate-rds.sh rehearsal|cutover
#   rehearsal: buyeoon_rehearsal DB에 복원한다. 실행 중인 서비스에는 영향이 없다.
#   cutover:   AWS 앱을 중지하고 buyeoon DB를 운영 데이터로 교체한 뒤 k3s 앱을 시작한다.
#              완료 전에 실패하면 AWS 앱을 다시 시작한다. 도메인은 변경하지 않는다.
# 2026-12-24에 전환을 완료했다. cutover를 다시 실행하면 k3s의 운영 데이터가 RDS의 이전 데이터로 교체된다.
set -euo pipefail
umask 077

mode=${1:-}
if [[ "${mode}" != rehearsal && "${mode}" != cutover ]]; then
    echo "사용법: $0 rehearsal|cutover" >&2
    exit 1
fi

server=${HOME_SERVER:-homeserver}
local_port=${LOCAL_PORT:-25432}
export AWS_REGION=${AWS_REGION:-ap-northeast-2}
script_dir=$(cd "$(dirname "$0")" && pwd)

work_dir=$(mktemp -d)
remote_dir=
tunnel_pid=
aws_app_stopped=false

close_tunnel() {
    if [[ -n "${tunnel_pid}" ]]; then
        pkill -P "${tunnel_pid}" 2>/dev/null || true
        kill "${tunnel_pid}" 2>/dev/null || true
        tunnel_pid=
    fi
}

# AWS 앱 컨테이너를 중지하거나 시작한다. 인수: stop 또는 start
aws_app() {
    local ids="docker ps -aq --filter label=com.docker.compose.project=buyeoon --filter label=com.docker.compose.service=app"
    local command_id
    command_id=$(aws ssm send-command --instance-ids "${instance_id}" --document-name AWS-RunShellScript \
        --parameters "{\"commands\":[\"set -e; id=\$(${ids}); test -n \\\"\$id\\\"; docker $1 \$id\"]}" \
        --query Command.CommandId --output text)
    sleep 2 # 명령이 조회 가능해지기 전에 wait를 호출하면 실패한다
    aws ssm wait command-executed --command-id "${command_id}" --instance-id "${instance_id}"
}

cleanup() {
    close_tunnel
    if [[ "${aws_app_stopped}" == true ]]; then
        echo "== 전환에 실패하여 AWS 앱을 다시 시작" >&2
        aws_app start || echo "AWS 앱을 시작하지 못했습니다. EC2에서 직접 시작해야 합니다." >&2
    fi
    rm -rf "${work_dir}"
    if [[ -n "${remote_dir}" ]]; then
        ssh "${server}" "rm -rf '${remote_dir}'" || echo "homeserver의 ${remote_dir}를 직접 삭제해야 합니다." >&2
    fi
}
trap cleanup EXIT

read_parameter() {
    aws ssm get-parameter --name "/buyeoon/db/$1" --with-decryption --query Parameter.Value --output text
}

# 다른 프로그램이 포트를 사용 중이면 RDS가 아닌 서버에 비밀번호를 보낼 수 있다.
if lsof -nP -iTCP:"${local_port}" -sTCP:LISTEN >/dev/null; then
    echo "로컬 포트 ${local_port}이 사용 중입니다. LOCAL_PORT로 다른 포트를 지정하세요." >&2
    exit 1
fi

if [[ "${mode}" == cutover ]]; then
    state=$(gh workflow list --all --json name,state --jq '.[] | select(.name == "Deploy Production") | .state')
    if [[ "${state}" != disabled_manually ]]; then
        echo "AWS 자동 배포가 활성화되어 있습니다. 먼저 실행하세요: gh workflow disable 'Deploy Production'" >&2
        exit 1
    fi
    read -r -p "k3s의 buyeoon DB를 RDS 데이터로 교체합니다. k3s에만 있는 데이터는 서비스에서 사라집니다. 계속하려면 cutover를 입력하세요: " answer
    [[ "${answer}" == cutover ]] || exit 1
fi

echo "== RDS 연결"
url=$(read_parameter url)
if [[ ! "${url}" =~ ^jdbc:postgresql://([^:/?]+)(:([0-9]+))?/([^?]+) ]]; then
    echo "/buyeoon/db/url 형식을 해석할 수 없습니다." >&2
    exit 1
fi
rds_host=${BASH_REMATCH[1]}
rds_port=${BASH_REMATCH[3]:-5432}
export PGDATABASE=${BASH_REMATCH[4]}
export PGHOST=127.0.0.1 PGPORT=${local_port} PGSSLMODE=require PGCONNECT_TIMEOUT=5
PGUSER=$(read_parameter username)
PGPASSWORD=$(read_parameter password)
export PGUSER PGPASSWORD

instance_id=$(aws ssm describe-instance-information \
    --query "InstanceInformationList[?PingStatus=='Online'].InstanceId" --output text)
if [[ ! "${instance_id}" =~ ^i-[0-9a-f]+$ ]]; then
    echo "경유할 EC2 인스턴스를 하나로 특정할 수 없습니다: ${instance_id}" >&2
    exit 1
fi

aws ssm start-session --target "${instance_id}" \
    --document-name AWS-StartPortForwardingSessionToRemoteHost \
    --parameters "host=${rds_host},portNumber=${rds_port},localPortNumber=${local_port}" \
    >"${work_dir}/tunnel.log" 2>&1 </dev/null &
tunnel_pid=$!
for _ in $(seq 30); do
    grep -q 'Waiting for connections' "${work_dir}/tunnel.log" && break
    kill -0 "${tunnel_pid}" 2>/dev/null || break
    sleep 1
done
if ! grep -q 'Waiting for connections' "${work_dir}/tunnel.log"; then
    cat "${work_dir}/tunnel.log" >&2
    exit 1
fi

if [[ "${mode}" == cutover ]]; then
    echo "== AWS 앱 중지"
    aws_app_stopped=true
    aws_app stop
    sessions=$(psql -X -v ON_ERROR_STOP=1 -Atqc "SELECT usename, application_name FROM pg_stat_activity
        WHERE datname = current_database() AND usename IS NOT NULL AND pid <> pg_backend_pid()")
    if [[ -n "${sessions}" ]]; then
        echo "RDS에 다른 접속이 남아 있습니다. 접속을 종료한 뒤 다시 실행하세요." >&2
        echo "${sessions}" >&2
        exit 1
    fi
fi

echo "== 덤프"
SECONDS=0
pg_dump --format=custom --file="${work_dir}/rds.dump"
dump_seconds=${SECONDS}
psql -X -v ON_ERROR_STOP=1 -Atqf "${script_dir}/database-summary.sql" >"${work_dir}/rds.summary"
close_tunnel
echo "덤프 ${dump_seconds}초, $(du -h "${work_dir}/rds.dump" | cut -f1)"

echo "== homeserver로 전송"
SECONDS=0
remote_dir=$(ssh "${server}" 'mktemp -d')
scp -q "${work_dir}/rds.dump" "${work_dir}/rds.summary" \
    "${script_dir}/database-summary.sql" "${script_dir}/restore-dump.sh" \
    "${script_dir}/../../k8s/app.yaml" "${server}:${remote_dir}/"
echo "전송 ${SECONDS}초"

echo "== 복원 (homeserver의 sudo 비밀번호를 입력)"
ssh -t "${server}" "sudo bash '${remote_dir}/restore-dump.sh' '${remote_dir}' '${mode}'"
aws_app_stopped=false

if [[ "${mode}" == cutover ]]; then
    echo "== 전환 완료: k3s 앱이 운영 데이터로 실행 중입니다. 도메인을 k3s로 전환하세요."
fi
