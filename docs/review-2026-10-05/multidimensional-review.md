# RELPKG1005 다방면 코드 리뷰 — 2026-10-05

캡처·프리뷰/동시성·메모리, 미디어/오디오·취소·원본 보존, 패키지 경계, 개발 문서의 네 범위를 독립적으로 검토했습니다. 실행 검증은 test.md RELPKG1005와 `/private/tmp/SG2801-devlogs/RELPKG1005/`를 기준으로 합니다.

## 발견과 조치

| 발견 | 조치 | 검증 |
|---|---|---|
| PCM 정렬 detached 작업에 호출자 취소가 전달되지 않음 | utility worker 소유·취소 전달, 청크별 확인, 완료 직전 취소 결과 정리 | 취소 시 원본 보존·IO 미실행 호스트 검사, 실기기 파일 검사 |
| 후속 마이크 정렬 실패 시 앞서 생성한 WAV가 남음 | 이번 시도의 생성 파일만 추적해 실패 때 정리 | valid PCM 다음 unreadable route 회귀, 원본 바이트 비교 |
| 긴 PCM 처리마다 8,192-frame buffer 재생성 | 한 bounded buffer 재사용 | full/partial 청크의 PCM prefix·포맷·원본 동일성 |
| 실제 하드웨어 한도 cache eligibility가 infinity 허용 | 유한 비용만 허용, MultiPhotoModeKit에 순수 정책 분리 | 정확한 key 범위, FIFO16, geometry/format/device 구분, 순차 role/device 쌍 검사 |
| 파노라마 제거 후 audit가 앱/registry import를 요구 | 활성 모듈 요구 목록에서 파노라마 제외 | 7 manifest·의존 cycle0·금지 ownership/import0 |
| writer의 비동기 블록이 raw AVFoundation 객체를 캡처 | 기존 Sendable streams owner로 일관되게 접근 | 호스트 컴파일 경고 확인·실기기 PIP/HDR/AAC export |
| hosted test가 앱의 정적 package class를 다시 링크해 중복 소유 | 테스트의 직접 package link를 제거하고 Debug BUNDLE_LOADER를 앱 debug.dylib로 지정 | 두 기기의 native19건씩 PASS·중복 class 경고0, Release loadable class4종 각각1회 확인 |
| Creator single preview가 작은 aspect-fit canvas와 source-fit 여백을 중복 적용 | 위 camera pane을 action row 아래까지 확대·두 렌더 경로에서 명시적 fill·프롬프터 경계 보존 | round7 화면에서 미완료를 발견해 round8로 수정, 최종 실제 화면은 test.md CRTPVW1005 |

인물 조명 강도0이 aperture blur를 무조건 건너뛴다는 초기 리뷰는 Swift comma 조건을 실제 실행해 반증했습니다. 제품 코드를 바꾸지 않았고 false positive 근거를 보존했습니다. 2ms writer readiness polling과 Core Image 조명 비용은 프로파일 근거가 없어 성능 결함으로 확정하거나 화질을 바꾸지 않았습니다.

## 구조와 비용

최대10개 조건 안에서 여덟 책임 단위를 정리했습니다: MultiPhoto 예산 정책, Preview consumer-aware buffer 정책, PCM boundary 처리, HUD/인물 guide geometry, 공유 셔터 지원 정책, MediaWallClock, hosted test class 소유, Creator preview/공유 toolbar 치수. 이 중 Preview·HUD·셔터와 PCM 기본 처리의 선행 구현을 보존하고 소스 커밋 a3a6491에 통합했습니다. 앱은 실제 카메라·Photos·진단·journal 조립을 맡습니다. 새 외부 의존성이나 simulator를 추가하지 않았습니다.

비용 개선은 동일 실패 graph 재시도 회피, FIFO16 cache, bounded pool의 consumer lease 반영, immutable reader copy 제거, PCM buffer 재사용/취소, 직렬 Xcode와 고정 DerivedData 재사용입니다. 포맷·해상도·FPS·HDR·화질·비트레이트를 noncritical에서 낮추지 않습니다. 기기 전체 개선률과 Release 30분 처리 시간은 새 측정 전까지 주장하지 않습니다.

## 남은 제품 수락

장시간 시험의 exact244 Photos 삭제는 requested/deleted244·remaining0·readbackverified로 완료했습니다. 두 기기의 실제 손 회전/UI, 인물 재촬영 품질, AirPods 실오디오, Video 요청HEVC/저장AVC 및 DualAspect606×1080·상하 여백을 별도 대기로 유지합니다. 새로운 대상 검사가 통과해도 이 범위를 닫지 않습니다. [pending-validation.md](pending-validation.md)를 따릅니다.

## 배포 확인

TestFlight1.0.2(14)는 처리VALID, ShotGuide Internal에 포함·IN_BETA_TESTING이며 API 및 실제 웹 그룹 빌드 목록/테스터 접근 가능 표시를 확인했습니다. 소스는 a3a6491ef5262abca64ccbb705795c84fe41e608, 앱/dSYM UUID42A48857-3263-31B2-8F4E-F98D53ECFB32입니다. 일반 심볼이 제거된 Release의 nm 검사 초기 실패는 보존하고 같은 archive의 loadable Objective-C class metadata로 검증했습니다. 아이폰11 최종 UI는 자동화 활성화 timeout/본문0으로 대기이며 테스트 동작 실패로 보고하지 않습니다.
