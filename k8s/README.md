# k3s 운영

운영 구성의 원본은 [아키텍처](../docs/architecture.md), 결정의 배경은 [ADR-017](../docs/adr/adr-017-home-k3s-operation.md)이다.

| 파일 | 내용 |
| --- | --- |
| `namespace.yaml` | `buyeoon` 네임스페이스 |
| `postgres.yaml` | StorageClass, 초기화 SQL, PostgreSQL |
| `postgres-backup.yaml` | R2 백업 CronJob |
| `postgres-restore-check.yaml` | 최신 백업의 복원 검증 Job |
| `app.yaml` | 백엔드 앱, Service, Ingress |
| `deployer-rbac.yaml` | CI 배포용 ServiceAccount와 권한 |
| `alloy-logs.yaml` | 기존 Loki·Prometheus로 로그·메트릭을 보내는 Alloy, 권한과 management port 접근 정책 |

cloudflared는 다른 서비스도 사용할 수 있는 클러스터 공용 구성이므로 별도의 `cloudflared` 네임스페이스에서 관리하고 이 저장소에 포함하지 않는다.

## Secret

모두 `buyeoon` 네임스페이스에 있으며 값은 Git에 저장하지 않는다.

| Secret | 키 | 생성 방법 |
| --- | --- | --- |
| `postgres-credentials` | `admin-password`, `app-password` | 직접 생성 |
| `buyeoon-app` | JWT, 카카오, Apple, TourAPI, 관리자 키 | `scripts/k3s/sync-runtime-secrets.sh` |
| `buyeoon-fcm` | `service-account.json` | `scripts/k3s/sync-runtime-secrets.sh` |
| `buyeoon-s3` | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | 직접 생성 |
| `app-deployer-token` | `ca.crt`, `token` | `deployer-rbac.yaml`을 적용하면 k3s가 생성 |
| `backup-r2` | `RCLONE_CONFIG_R2_ENDPOINT`, `RCLONE_CONFIG_R2_ACCESS_KEY_ID`, `RCLONE_CONFIG_R2_SECRET_ACCESS_KEY` | 직접 생성 |

Secret을 변경한 뒤에는 앱을 다시 시작해야 한다.

## 앱 배포

`main`에 병합하면 `.github/workflows/deploy-production.yml`이 테스트, 이미지 빌드, 배포를 순서대로 수행한다. 결정의 배경은 [ADR-018](../docs/adr/adr-018-k3s-automatic-deployment.md)이다.

- 자동으로 적용하는 파일은 `app.yaml`뿐이다. 나머지 manifest는 homeserver에서 직접 적용한다.
- `app.yaml`의 이미지는 비어 있으며 배포할 때 `scripts/k3s/deploy.sh`가 지정한다. 파일을 직접 적용하면 Deployment 변경이 거부된다.
- `app.yaml`에 새 리소스를 추가하면 `deployer-rbac.yaml`의 권한도 확장하여 먼저 적용해야 한다.

### 배포에 실패했을 때

- 새 마이그레이션이 없으면 이전 버전으로 자동 롤백한다. 롤백에 성공해도 워크플로는 실패로 표시된다.
- 새 마이그레이션이 있으면 롤백하지 않는다. 이전 앱이 변경된 스키마와 호환되는지 확인한 뒤 직접 조치한다.
- Actions 로그가 공개되므로 앱 로그는 출력하지 않는다. homeserver에서 확인한다.

```bash
ssh -t homeserver 'sudo k3s kubectl -n buyeoon logs deployment/app --tail=200'
```

직접 롤백할 때 실행한다. Flyway 마이그레이션은 되돌리지 않는다.

```bash
ssh -t homeserver 'sudo k3s kubectl -n buyeoon rollout undo deployment/app'
```

### 최초 설정

순서를 지켜야 한다. Tunnel 경로를 Access보다 먼저 추가하면 k3s API가 인터넷에 노출된다.

1. CI용 계정과 권한을 생성한다.

   ```bash
   scp k8s/deployer-rbac.yaml homeserver:buyeoon-k8s/
   ```

   ```bash
   ssh -t homeserver 'sudo k3s kubectl apply -f buyeoon-k8s/deployer-rbac.yaml'
   ```

2. Cloudflare Zero Trust에서 CI 전용 서비스 토큰을 생성하고 만료일을 기록한다.
3. k3s API용 호스트 이름으로 Self-hosted Access 애플리케이션을 생성한다. 정책은 동작을 `Service Auth`로 지정하고 2번의 서비스 토큰만 허용한다.
4. 기존 Tunnel에 같은 호스트 이름의 경로를 추가한다. 유형은 `TCP`, 주소는 `kubernetes.default.svc.cluster.local:443`이다.
5. GitHub `production` 환경에 Secret을 등록한다. `PUBLIC_HEALTH_URL`은 이미 등록된 변수를 사용한다.

   | Secret | 값 |
   | --- | --- |
   | `K3S_API_HOSTNAME` | 3번의 호스트 이름 |
   | `CF_ACCESS_CLIENT_ID`, `CF_ACCESS_CLIENT_SECRET` | 2번의 서비스 토큰 |
   | `K3S_CA_CERT`, `K3S_DEPLOY_TOKEN` | 아래 명령으로 등록 |

   토큰을 화면에 출력하지 않도록 homeserver의 메모리 파일 시스템을 거쳐 등록한다.

   ```bash
   ssh -t homeserver 'umask 077; for key in ca.crt token; do sudo k3s kubectl -n buyeoon get secret app-deployer-token -o go-template="{{index .data \"$key\" | base64decode}}" >/dev/shm/deployer-$key; done'
   ```

   ```bash
   ssh homeserver 'cat /dev/shm/deployer-ca.crt' | gh secret set K3S_CA_CERT --env production
   ```

   ```bash
   ssh homeserver 'cat /dev/shm/deployer-token' | gh secret set K3S_DEPLOY_TOKEN --env production
   ```

   ```bash
   ssh homeserver 'rm /dev/shm/deployer-ca.crt /dev/shm/deployer-token'
   ```

6. 워크플로가 `main`에 병합되었는지 확인한 뒤 활성화하고 실행한다. 병합하기 전에 활성화하면 이전의 EC2 배포가 실행될 수 있다.

   ```bash
   gh workflow enable deploy-production.yml
   ```

   ```bash
   gh workflow run deploy-production.yml --ref main
   ```

7. 첫 실행은 GHCR 패키지가 비공개이므로 이미지 확인 단계에서 실패하며 운영 중인 앱은 변경되지 않는다. 패키지 설정에서 공개로 전환한 뒤 실패한 작업을 다시 실행한다.

### 토큰 교체

- Access 서비스 토큰: 만료 전에 새로 발급하여 Access 정책과 GitHub Secret을 함께 변경한다.
- ServiceAccount 토큰: `app-deployer-token` Secret을 삭제하면 즉시 폐기된다. `deployer-rbac.yaml`을 다시 적용한 뒤 5번의 명령으로 등록한다.

## 앱 로그 수집

`alloy-logs.yaml`은 앱 배포와 별도로 수동 적용한다. Alloy는 `observability` namespace에서 실행하고 Kubernetes API로 `buyeoon`의 `app` Pod에 있는 `app` 컨테이너만 읽는다. 로그는 내부망의 기존 Loki로 보낸다.

```bash
ssh homeserver 'export KUBECONFIG="$HOME/.kube/homeserver.yaml"; kubectl apply -f - && kubectl -n observability rollout status deployment/alloy-logs --timeout=180s' < k8s/alloy-logs.yaml
```

Grafana Explore의 Loki datasource에서 `{namespace="buyeoon", app="app", container="app"}`을 조회한다. 최근 새 로그가 없다면 시간 범위를 늘린다. 최초 수집 시 오래된 로그는 Loki의 chunk가 저장된 뒤에 조회될 수 있다.

ConfigMap만 바꾼 경우 `kubectl -n observability rollout restart deployment/alloy-logs`로 적용한다. 수집을 중단하려면 `kubectl -n observability scale deployment/alloy-logs --replicas=0`을 실행한다. 앱에는 영향이 없고, 이미 저장된 로그는 Loki 보관 정책에 따른다.

## 컨테이너 메트릭

같은 Alloy가 두 노드의 kubelet `/metrics/cadvisor`를 30초마다 HTTPS로 scrape한다. ServiceAccount의 token·CA로 인증하며, 권한은 manifest에 지정된 두 노드의 `nodes/metrics` 조회로 제한한다. 노드 이름이나 내부 IP가 바뀌면 manifest의 권한과 scrape target을 함께 갱신한다.

Grafana Explore의 Prometheus datasource에서 아래 쿼리를 실행한다. `up{job="k3s-cadvisor"}`는 두 노드 모두 `1`이어야 한다.

```promql
sum by (pod) (rate(container_cpu_usage_seconds_total{job="k3s-cadvisor", namespace="buyeoon", container="app"}[5m]))
container_memory_working_set_bytes{job="k3s-cadvisor", namespace="buyeoon", container="app"}
```

메트릭만 롤백하려면 로그만 수집하던 이전 manifest를 적용하고 Alloy를 재시작한 뒤, `alloy-kubelet-metrics` ClusterRoleBinding과 ClusterRole을 제거한다. 기존 systemd node_exporter와 Prometheus의 `node` job은 변경하지 않는다.

## Spring 메트릭

처음 활성화할 때는 **앱 배포 전에** `alloy-logs.yaml`을 수동 적용하고 Alloy를 재시작한다. 이 파일의 NetworkPolicy는 기존 앱 HTTP `8080` 접근을 유지하고, Pod에서 management port `9091`로 오는 트래픽은 `observability`의 Alloy Pod에서만 허용한다. 앱 CI가 새 이미지를 배포하면 Alloy가 `metrics` port를 발견해 `/actuator/prometheus`를 scrape한다. 공개 Service와 Ingress는 수정하지 않는다.

배포 후 Grafana Explore에서 `up{job="buyeoon-app"}`가 `1`이고 `jvm_memory_used_bytes{job="buyeoon-app"}`와 `http_server_requests_seconds_count{job="buyeoon-app"}`가 조회되는지 확인한다. 요청 지연은 `http_server_requests_seconds_bucket`으로 계산한다. 공개 `/actuator/health`는 계속 `200`을 반환하고, 공개 `/actuator/prometheus` 요청에는 메트릭이 나오지 않아야 한다.

메트릭을 되돌릴 때는 이전 앱 이미지와 `app.yaml`로 먼저 복구한다. 그 후 이전 Alloy 설정을 적용하고 필요하면 `app-metrics-ingress` NetworkPolicy를 제거한다.

## 백업 복원 검증

```bash
ssh -t homeserver 'sudo sh -c "k3s kubectl -n buyeoon delete job postgres-restore-check --ignore-not-found && k3s kubectl apply -f buyeoon-k8s/postgres-restore-check.yaml && k3s kubectl -n buyeoon wait --for=condition=complete job/postgres-restore-check --timeout=5m; k3s kubectl -n buyeoon logs job/postgres-restore-check --all-containers"'
```
