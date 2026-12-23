# Architecture Decision Records

확정된 아키텍처 결정을 종류별 ADR로 관리한다.

- [ADR-001: 소셜 계정은 로그인된 회원이 명시적으로 연결한다](./adr-001-social-account-linking.md)
- [ADR-002: 장소 위치는 PostGIS geography로 저장한다](./adr-002-postgis-geography.md)
- [ADR-003: 배지는 메트릭 Provider와 데이터 조건으로 판정한다](./adr-003-badge-metric-provider.md)
- [ADR-004: 상태 컬럼은 명확한 생명주기가 있을 때만 둔다](./adr-004-explicit-lifecycle-status.md)
- [ADR-006: 배포는 GitHub Actions·ECR·SSM, 인프라는 AWS Console로 관리한다](./adr-006-deployment-and-infrastructure.md)
- [ADR-005: MVP는 단일 EC2와 Private RDS로 운영한다](./adr-005-single-ec2-private-rds.md)
- [ADR-007: MVP는 애플리케이션 시작 시 Flyway를 실행한다](./adr-007-database-permissions.md)
- [ADR-012: 서비스 세션은 단기 JWT와 회전형 Refresh Token으로 관리한다](./adr-012-jwt-refresh-token-session.md)
- [ADR-010: 백엔드는 모듈러 모놀리스와 인프로세스 작업으로 시작한다](./adr-010-modular-monolith.md)
- [ADR-009: 운영 관측성은 CloudWatch로 통합한다](./adr-009-cloudwatch-observability.md)
- [ADR-008: 이미지는 Private S3와 Presigned URL로 제공한다](./adr-008-private-mission-photos.md)
- [ADR-011: iOS 단일 출시를 Flutter 기능 중심 구조로 구현한다](./adr-011-flutter-ios-architecture.md)
- [ADR-013: 장소 데이터는 관리자 API로 TourAPI를 동기화한다](./adr-013-tourapi-place-sync.md)
- [ADR-014: detailImage2 도입을 보류하고 대표이미지 결측은 폴백·큐레이션으로 처리한다](./adr-014-tourapi-detail-image-deferred.md)
- [ADR-015: TourAPI 대표이미지의 출처와 이용허락 유형을 보존한다](./adr-015-tourapi-image-attribution.md)
- [ADR-016: 이월 포인트는 만료 시각을 두지 않는다](./adr-016-indefinite-carry-over-points.md)
- [ADR-017: 운영 환경은 홈 k3s에서 실행한다](./adr-017-home-k3s-operation.md)
- [ADR-018: k3s 배포는 GitHub Actions에서 Cloudflare Access를 거쳐 수행한다](./adr-018-k3s-automatic-deployment.md)
