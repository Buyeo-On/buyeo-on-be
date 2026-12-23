# k3s 운영

운영 구성의 원본은 [아키텍처](../docs/architecture.md), 결정의 배경은 [ADR-017](../docs/adr/adr-017-home-k3s-operation.md)이다.

| 파일 | 내용 |
| --- | --- |
| `namespace.yaml` | `buyeoon` 네임스페이스 |
| `postgres.yaml` | StorageClass, 초기화 SQL, PostgreSQL |
| `postgres-backup.yaml` | R2 백업 CronJob |
| `postgres-restore-check.yaml` | 최신 백업의 복원 검증 Job |
| `app.yaml` | 백엔드 앱, Service, Ingress |

cloudflared는 다른 서비스도 사용할 수 있는 클러스터 공용 구성이므로 별도의 `cloudflared` 네임스페이스에서 관리하고 이 저장소에 포함하지 않는다.

## Secret

모두 `buyeoon` 네임스페이스에 있으며 값은 Git에 저장하지 않는다.

| Secret | 키 | 생성 방법 |
| --- | --- | --- |
| `postgres-credentials` | `admin-password`, `app-password` | 직접 생성 |
| `buyeoon-app` | JWT, 카카오, Apple, TourAPI, 관리자 키 | `scripts/k3s/sync-runtime-secrets.sh` |
| `buyeoon-fcm` | `service-account.json` | `scripts/k3s/sync-runtime-secrets.sh` |
| `buyeoon-s3` | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` | 직접 생성 |
| `backup-r2` | `RCLONE_CONFIG_R2_ENDPOINT`, `RCLONE_CONFIG_R2_ACCESS_KEY_ID`, `RCLONE_CONFIG_R2_SECRET_ACCESS_KEY` | 직접 생성 |

Secret을 변경한 뒤에는 앱을 다시 시작해야 한다.

## 앱 배포

`main`에 병합해도 자동으로 배포되지 않는다. 저장소 루트에서 배포할 커밋을 기준으로 실행한다.

```bash
tag=$(git rev-parse --short=7 HEAD)
git archive "$tag" | ssh homeserver "docker build --provenance=false -t buyeoon/app:$tag -"
ssh -t homeserver "docker save buyeoon/app:$tag | sudo k3s ctr images import -"
```

`app.yaml`의 이미지 태그를 변경하고 homeserver에 복사한 뒤 적용한다.

```bash
scp k8s/app.yaml homeserver:buyeoon-k8s/
ssh -t homeserver 'sudo sh -c "k3s kubectl apply -f buyeoon-k8s/app.yaml && k3s kubectl -n buyeoon rollout status deployment/app --timeout=3m"'
```

문제가 있으면 이미지 태그를 이전 값으로 되돌려 다시 적용한다. Flyway 마이그레이션은 되돌리지 않는다.

## 백업 복원 검증

```bash
ssh -t homeserver 'sudo sh -c "k3s kubectl -n buyeoon delete job postgres-restore-check --ignore-not-found && k3s kubectl apply -f buyeoon-k8s/postgres-restore-check.yaml && k3s kubectl -n buyeoon wait --for=condition=complete job/postgres-restore-check --timeout=5m; k3s kubectl -n buyeoon logs job/postgres-restore-check --all-containers"'
```
