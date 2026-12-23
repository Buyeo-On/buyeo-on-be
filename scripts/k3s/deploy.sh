#!/usr/bin/env bash
# k8s/app.yaml에 이미지를 지정하여 배포하고, 실패하면 새 마이그레이션이 없을 때만 이전 버전으로 되돌린다.
# 현재 kubectl 컨텍스트를 사용한다. 이전 배포와 마이그레이션을 비교하므로 전체 Git 기록이 필요하다.
# 사용법: PUBLIC_HEALTH_URL=<주소> scripts/k3s/deploy.sh <저장소>:<커밋 SHA>
set -euo pipefail

image=${1:?배포할 이미지를 지정해야 합니다.}
: "${PUBLIC_HEALTH_URL:?PUBLIC_HEALTH_URL이 필요합니다.}"
rollout_timeout=${ROLLOUT_TIMEOUT:-5m}
commit=${image##*:}
migrations=src/main/resources/db/migration

cd "$(dirname "$0")/../.."
kubectl() { command kubectl -n buyeoon "$@"; }

if [[ $(grep -c 'image: ""' k8s/app.yaml) -ne 1 ]]; then
    echo 'k8s/app.yaml에 image: "" 항목이 정확히 하나 있어야 합니다.' >&2
    exit 1
fi

previous_image=$(kubectl get deployment app -o jsonpath='{.spec.template.spec.containers[0].image}')
revision() { kubectl get deployment app -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}'; }
previous_revision=$(revision)
echo "== 배포: ${previous_image} → ${image}"

deploy() {
    sed "s|image: \"\"|image: ${image}|" k8s/app.yaml | kubectl apply -f - &&
        kubectl rollout status deployment/app --timeout="${rollout_timeout}" &&
        curl --fail --silent --show-error --output /dev/null --max-time 10 \
            --retry 5 --retry-delay 10 --retry-all-errors "${PUBLIC_HEALTH_URL}"
}

if deploy; then
    echo "== 배포 완료"
    exit 0
fi

echo "== 배포 실패" >&2
kubectl get pods -l app=app || true

if [[ $(revision) == "${previous_revision}" ]]; then
    echo "Pod 구성이 바뀌지 않아 롤백하지 않습니다." >&2
    exit 1
fi

# 이전 커밋을 찾을 수 없을 때도 git diff가 실패하므로 롤백하지 않는다.
if ! git diff --quiet "${previous_image##*:}" "${commit}" -- "${migrations}"; then
    echo "새 마이그레이션이 있거나 이전 커밋을 확인할 수 없어 자동으로 롤백하지 않습니다. 직접 확인해야 합니다." >&2
    exit 1
fi

echo "== 이전 버전으로 롤백: ${previous_image}" >&2
kubectl rollout undo deployment/app --to-revision="${previous_revision}"
kubectl rollout status deployment/app --timeout="${rollout_timeout}"
echo "이전 버전으로 되돌렸습니다. 새 버전은 배포되지 않았습니다." >&2
exit 1
