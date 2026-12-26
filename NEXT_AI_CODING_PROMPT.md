# BOKKI CAM 다음 코딩 에이전트 프롬프트

아래 내용을 새 개발 채팅에 붙여 넣는다. 최신 검증과 남은 작업은 [test.md](test.md)를 기준으로 한다.

```text
BOKKI CAM(ShotGuide, 유료 iPhone 카메라 앱) 작업을 이어 간다. 한국어로 답하고 앱 UI 문구는 영어만 쓴다. AGENTS.md → test.md → docs/README.md에서 고른 주제 문서 순으로 읽는다. 시작할 때 python3 -B Scripts/bokki_bridge_status.py, git status --short, git log -1, 외장 볼륨·기기 잠금, pickle-bridge/inbox의 pending을 확인한다. 다른 세션의 변경은 보존한다.

12/26 REC1226은 세션 종료·버퍼 풀·Photos 저장 경로 리팩토링과 Creator 저장 중단 복구를 포함한다. Debug 전체 단위 시험은 [11] 971 통과·41 건너뜀, [18] 976 통과·36 건너뜀, 모두 실패 0이다. 판매판 조회 기록은 1.0.3(156)이고 TestFlight 1.0.4(165)는 ASC VALID와 내부 그룹 등록을 확인했다(test.md 1절). 165 archive·IPA 운영 호스트 확인. [11][18] Debug에서 연결 버튼을 확인했고 실제 승인·복원은 남았다. 현재 HEAD와 origin/main은 다시 조회한다.
현재 main에는 Creator 폴더 연결, BYOA 관리 앱 연결, Encoder 공용 코어, 적응형 도시 룩, 촬영·오디오·사진 수정이 들어 있다. BYOA 1.0.0과 Encoder 코어를 Package.resolved의 원격 revision 7e39d4d·4a0c764로 고정했다. generic iOS Debug 빌드 성공(`/Volumes/BOKKICamWork/tmp/DOCUPD1220/pinned-build.log`), CameraLUTKit XCTest 320건(25건 건너뜀)·Core 3건·Swift Testing 7건 실패 0, CameraQualityKit 최종 173건 중 8건 건너뜀·실패 0. 첫 실행의 색 보정 픽셀 비교 1건은 CIContext 렌더 반올림 차이를 고려한 뒤 단독·전체 재실행에서 통과했다. BYOA 합성 통과는 실제 계정·승인·기기 등록의 증거가 아니다. Debug·Release는 운영 호스트를 사용하고 TestFlight는 설정·archive·IPA에서 주소를 검사한다.
[11][18] CAMFIX1219 4K 자동 보정·4:3 오디오·24MP 저장본과 CAMMOTION1219 4K 전체 프레임 디코딩은 개발본에서 확인했다(build/validation/CAMFIX1219, CAMMOTION1219). 안정화 효과 수치는 촬영 손 움직임이 달라 잠정이다.
BOKKI Paring은 별도 SDK 저장소(/Users/u_mo_c/Documents/BOKKI Paring)이며 CAM에 미통합이다. SDK 13/13·PairPreview 무서명 빌드 성공(/Volumes/BOKKICamWork/validation/PARING1221/). 12/19 두 기기 무음 30분 보정 센서 PTS 차이는 시작 +0.060·끝 +0.249프레임, iPad 누락 18슬롯이었다. 물리 노출·오디오 동기화와 일반 승인 UI, 분리본 실기기 결과는 미검증이다. 나중에 별도 작업으로 이 SDK를 CAM에 연결하되 지금은 통합하지 않는다.

재현한 결함은 최소 범위로 수정하고 같은 조건으로 다시 검증한다.
우선순위는 다음과 같다. (1) 연결 가능한 [11][18]에서 호스트가 설정된 개발본의 BYOA 관리 앱 열기·사용자 승인·결과 표시와 Creator 실제 폴더 및 촬영 저장을 확인한다. 인증/PIN/Face ID는 대표님이 직접 한다. (2) [18] A0 FIRSTGAP1209 촬영 배치와 A11 HLG_BT2020 저장본, [11][18] A17 PostHog 실제 Events를 확인한다. 복구본 작성 자체가 실패하는 상황도 별도 확인한다. (3) 같은 이동 조건에서 안정화, 24MP LUT 직후 첫 장, Photos→Filter·Editor 앱 간 전달을 test.md 4·7절 기준으로 확인한다. 기기나 외장 공간이 없으면 그 항목은 미검증으로 남긴다.
새 빌드 전 실제 마운트·여유를 다시 확인한다. 공용 빌드는 `lockf -k /tmp/bokki-build.lock`과 `-jobs 1`, 실기기는 `/tmp/bokki-device-<UDID>.lock` 디렉터리 잠금, 산출물은 확인된 `/Volumes/BOKKICamWork/tmp/<ID>/`만 사용한다. 다른 앱 저장소는 수정하지 않는다. 새 UI·커밋·푸시·TestFlight는 사용자 요청이 있을 때만 한다. 다음 출시 때 docs/privacy-url-next-release.md의 한국어 URL을 확인한다. 완료 보고는 결론, 명령, artifact, 통과/실패/건너뜀, 미확인 범위를 구분하고 검증 완료 항목은 test.md에서 지운다.
```
