# ADR-018: k3s 배포는 GitHub Actions에서 Cloudflare Access를 거쳐 수행한다

- **상태:** 승인됨
- **결정일:** 2026-12-24

## 맥락

[ADR-017](./adr-017-home-k3s-operation.md)로 운영 환경을 홈 k3s로 옮기면서 이미지 빌드와 배포를 수동으로 수행하고 있다. 인바운드 포트를 열지 않는 원칙을 유지하면서 `main`의 커밋을 자동으로 배포해야 한다. 저장소와 Actions 로그는 공개되어 있다.

## 결정

- GitHub Actions가 테스트를 통과한 `main` 커밋의 amd64 이미지를 빌드하고 커밋 SHA 태그로 GHCR의 공개 패키지에 저장한다.
- GitHub Actions는 기존 Cloudflare Tunnel로 k3s API에 접속한다. Cloudflare Access는 CI 전용 서비스 토큰만 허용한다.
- 배포에는 CI 전용 ServiceAccount를 사용하고 권한을 `buyeoon` 네임스페이스의 `app` 리소스 변경으로 제한한다. 요청을 전달하는 cloudflared에는 Kubernetes 권한을 부여하지 않는다.
- 접속 정보와 토큰은 `main`만 사용할 수 있는 GitHub `production` 환경에 저장한다.
- `k8s/app.yaml`만 자동으로 적용한다. PostgreSQL, 백업과 권한 manifest는 수동으로 적용한다.
- rollout과 공개 헬스 체크로 배포 결과를 확인한다. 실패하면 새 Flyway 마이그레이션이 없을 때만 이전 버전으로 자동 롤백한다.

## 결과

- 배포를 위해 homeserver에 접속하거나 인바운드 포트를 열 필요가 없다.
- k3s API의 공개 호스트 이름이 생긴다. Access와 Kubernetes 인증을 모두 통과해야 접근할 수 있지만, Access 정책을 제거하면 API 인증만 남는다.
- 배포용 ServiceAccount는 Secret을 직접 조회할 수 없지만, Deployment를 변경하여 같은 네임스페이스의 Secret을 Pod에 연결할 수 있다. 배포용 토큰이 유출되면 운영 비밀값이 유출된 것으로 간주한다.
- 만료되지 않는 ServiceAccount 토큰과 만료되는 Access 서비스 토큰을 관리해야 한다. 서비스 토큰이 만료되면 배포가 실패한다.
- 앱 로그가 공개되지 않도록 배포 실패 시에도 Pod 상태만 출력한다. 원인은 homeserver에서 확인해야 한다.
- 마이그레이션이 포함된 배포가 실패하면 직접 조치할 때까지 서비스가 중단될 수 있다.

## 기각한 대안

- homeserver의 self-hosted runner: 공개 저장소의 외부 PR 코드가 홈 서버에서 실행될 위험이 있다.
- Tailscale: 공개 호스트 이름이 필요하지 않지만 ACL과 인증을 추가로 관리해야 한다. 이미 사용 중인 Cloudflare로 같은 목적을 달성할 수 있다.
- Argo CD·Flux: 서비스 하나를 운영하는 현재 규모에 비해 관리할 구성 요소가 많다.
