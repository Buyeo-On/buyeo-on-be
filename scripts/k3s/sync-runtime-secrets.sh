#!/usr/bin/env bash
# 운영 비밀값을 AWS Parameter Store에서 읽어 k3s의 buyeoon-app, buyeoon-fcm Secret에 저장한다.
# DB와 S3 접속 정보는 k3s에서 별도로 관리하므로 옮기지 않는다.
# 사용법: AWS_PROFILE=<프로필> scripts/k3s/sync-runtime-secrets.sh
set -euo pipefail

server=${HOME_SERVER:-homeserver}
export AWS_REGION=${AWS_REGION:-ap-northeast-2}

read_parameter() {
    aws ssm get-parameter --name "/buyeoon/$1" --with-decryption --query Parameter.Value --output text
}

environment=
add() {
    local value
    value=$(read_parameter "$2")
    if [[ -z "${value}" || "${value}" == *$'\n'* ]]; then
        echo "/buyeoon/$2 값이 비어 있거나 여러 줄입니다." >&2
        exit 1
    fi
    environment+="$1=${value}"$'\n'
}

echo "== Parameter Store 조회"
add JWT_SECRET jwt/secret-base64
add KAKAO_APP_ID social/kakao/app-id
add ADMIN_API_KEY admin/api-key
add TOURAPI_SERVICE_KEY tourapi/service-key
add APPLE_LOGIN_ENABLED social/apple/enabled
add APPLE_CLIENT_ID social/apple/client-id
add APPLE_TEAM_ID social/apple/team-id
add APPLE_KEY_ID social/apple/key-id
add APPLE_PRIVATE_KEY_BASE64 social/apple/private-key-base64
service_account=$(read_parameter fcm/service-account-json)
echo "운영 환경의 FCM_ENABLED=$(read_parameter fcm/enabled) (k3s에서는 app.yaml의 값을 사용)"

# sudo가 터미널로 비밀번호를 받으므로 비밀값은 homeserver의 메모리 파일 시스템을 거쳐 전달한다.
remote_dir=$(ssh "${server}" 'mktemp -d -p /dev/shm')
trap 'ssh "${server}" "rm -rf \"${remote_dir}\"" || echo "homeserver의 ${remote_dir}를 직접 삭제해야 합니다." >&2' EXIT
printf '%s' "${environment}" | ssh "${server}" "umask 077; cat >'${remote_dir}/app.env'"
printf '%s' "${service_account}" | ssh "${server}" "umask 077; cat >'${remote_dir}/service-account.json'"

echo "== Secret 저장 (homeserver의 sudo 비밀번호를 입력)"
ssh -t "${server}" "sudo bash -euo pipefail -c '
save() { k3s kubectl -n buyeoon create secret generic \"\$@\" --dry-run=client -o yaml | k3s kubectl apply --server-side --force-conflicts -f -; }
save buyeoon-app --from-env-file=${remote_dir}/app.env
save buyeoon-fcm --from-file=${remote_dir}/service-account.json
'"
