# ADR-017: 운영 환경은 홈 k3s에서 실행한다

- **상태:** 승인됨
- **결정일:** 2026-12-24

## 맥락

백엔드와 DB를 AWS의 단일 EC2와 RDS에서 직접 관리하는 홈 k3s 클러스터로 옮긴다. 단일 호스트 장애와 배포 중 일시 중단을 허용하는 MVP 운영 수준은 [ADR-005](./adr-005-single-ec2-private-rds.md)와 같다.

## 결정

- Cloudflare Tunnel → Traefik → Spring Boot 순서로 요청을 처리하고 공유기와 서버의 인바운드 포트를 열지 않는다.
- PostgreSQL 18·PostGIS를 단일 복제본 StatefulSet으로 실행하고 클러스터 내부에서만 접근한다. 데이터는 노드의 로컬 디스크에 저장하며 PVC를 삭제해도 보존한다.
- 앱과 PostgreSQL은 유일한 x86_64 노드에 배치한다.
- DB를 매일 04:00(KST)에 Cloudflare R2로 백업하고 7일 뒤 삭제하며, 복원 검증 Job으로 복원 가능 여부를 확인한다.
- 이미지는 [ADR-008](./adr-008-private-mission-photos.md)대로 S3를 계속 사용한다. EC2 Instance Role을 사용할 수 없으므로 이미지 버킷의 `public/`·`private/` 객체로 권한을 제한한 IAM User의 Access Key를 사용한다.
- 비밀값의 원본은 Parameter Store에 두고 k3s Secret으로 동기화한다. DB, S3와 R2 접속 정보는 k3s Secret에 직접 생성한다.
- 앱은 Recreate 방식으로 배포하여 두 버전이 같은 DB에서 동시에 실행되지 않게 한다.

## 결과

- homeserver, 가정의 전원 또는 인터넷 회선에 장애가 발생하면 서비스 전체가 중단된다.
- RDS의 PITR을 사용할 수 없으므로 장애 시 마지막 백업 이후의 데이터를 최대 약 하루치 잃을 수 있다.
- 만료되지 않는 AWS Access Key를 관리하고 교체해야 한다.
- CloudWatch로 로그를 전송하지 않으므로 로그의 30일 보관을 보장하지 않는다.
- 이미지 빌드와 배포는 [ADR-018](./adr-018-k3s-automatic-deployment.md)에 따라 자동화한다.
- [개인정보처리방침](../legal/release-v1/03_개인정보처리방침.md)과 [위치기반서비스이용약관](../legal/release-v1/02_위치기반서비스이용약관.md)은 회원 DB와 백업을 AWS 서울 리전에 보관한다고 고지하므로 현재 구성과 다르다. 고지 내용의 개정은 후속 작업이다.
- 장애와 백업 실패를 알리는 수단이 없다. 알림은 후속 작업이다.

## 기각한 대안

- Argo CD로 배포하는 방식: 서비스 하나를 운영하는 현재 규모에 비해 관리할 구성 요소가 많다.
- 이미지를 R2로 옮기는 방식: 기존 S3 객체와 Presigned URL 흐름을 그대로 유지한다.
