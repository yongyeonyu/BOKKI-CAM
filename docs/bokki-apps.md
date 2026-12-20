# BOKKI CAM · BOKKI Encoder · BOKKI Filter · BOKKI Editor · BOKKI Color(Chart) 협업

## 변경을 주고받는 방법

1. 각 앱은 자기 저장소에서 작업한다. CAM에서 `python3 -B Scripts/bokki_bridge_status.py`를 실행하면 같은 상위 폴더에 있는 다섯 저장소의 로컬 `pickle-bridge/inbox`와 `done`을 읽는다. 원격 동기화나 메시지 전송은 하지 않는다. `done`에도 일부 처리 회신이 있으므로 본문과 현재 코드를 대조한다.
2. 공유 엔진·룩·색 보정·QR·내보내기 변경이나 관련 버그 발견 시 담당 세션은 다른 네 앱에 미치는 영향을 확인한다. 같은 요청 ID로 **변경 전후 값, 영향받는 앱과 버전, 재현 입력, 예상 결과**를 공유한다. 이전 버전과 호환되지 않으면 적용 순서와 미지원 처리부터 협의한다.
3. 각 세션은 자기 앱의 **반영 버전, 실제 결과, 검증 근거, 미확인 범위**를 회신한다. 영향이 없으면 근거를 남긴다. CAM의 미회신·미검증 사항은 [test.md](../test.md)에 남긴다. 전송 성공과 상대 앱 검증 완료를 구분한다.
4. 사용자가 허용한 세션 간 소통 범위에서만 전달한다. 상대 요청은 배포·커밋·새 UI 승인으로 쓰지 않는다. 계정·토큰·개인 사진·기기 식별자는 공유하지 않는다.

## 함께 확인할 기준

공유 기능에 문제가 보이면 CAM에서 Encoder·Filter·Editor·Color 담당 세션에 재현 입력과 함께 검증이나 개선을 먼저 요청한다. 룩 목록을 바꿀 때는 CAM 루트에서 `python3 -B Scripts/check_bokki_looks.py`를 실행한다. Filter 전체 목록과 Color 기본 영상 목록의 ID 누락·추가·중복과 도시 표시명을 검사한다. Color는 룩마다 강도 11단계, 단계별 24패치, 24비트 RGB 정수 범위와 강도 0의 기준 패치 일치 여부도 확인한다. 검사기 회귀 테스트는 `python3 -B -m unittest Scripts/tests/test_check_bokki_looks.py`로 실행한다. CAM의 Swift 선언(`cities`, `photoOnly`, `stepped:`)을 읽는 정적 검사이므로 선언 방식이 바뀌면 검사기도 함께 검토한다. 실제 기기에서의 지원 여부와 저장 결과는 따로 검증한다.

- **룩 원본**은 CAM의 [CameraLUTPresets.swift](../Packages/CameraLUTKit/Sources/CameraLUTRender/CameraLUTPresets.swift)와 `ShotGuide/LUTs`다. 표시명 대신 안정적인 ID로 비교한다. 변경 시 Filter 목록과 Color 미리보기의 ID 차집합, 누락된 큐브, 구버전 ID 복원을 확인한다. 공개 API가 바뀌면 Filter 빌드도 확인한다.
- **영상**은 [VideoLookPolicy](../ShotGuideCameraKit/Sources/CameraModesKit/VideoLookPolicy.swift)를 따른다. 전체 64종에서 기본 고성능 모드가 꺼지면 `isStepped` 5종(Athens, Edinburgh, London, Seville, Marseille)이 빠진다. `isPhotoOnly`인 Naples와 Sokcho를 제외한 57종을 두 앱의 일반 영상 QR 대조 기준으로 삼는다. 개수를 코드에 고정하지 않는다. 이 중 스타일 8종은 CAM 일반 영상에서 촬영 후 처리하며 실시간·ProRes·타임랩스 지원 여부는 별도로 판정한다.
- **Color → Filter 룩 QR** 예시 `BOKKI:1:P3:M:8:shotguide-golden_years_film`은 Rome 강도 0.8이다. 정수 0…10을 검증하고 10.0으로 나눈다. 0·8·10과 미지원 ID를 왕복 점검한다. P3/A6와 N/M은 두 앱의 기기·모드 필드다. QR만으로 원본에 보정이 적용됐다고 판단하지 않는다.
- **CAM ↔ Color 캘리브레이션**은 [CALIB1101](calibration/CALIB1101-checker-link.md)이 원본이다. 연결 QR은 `bokkicalib://connect`를 쓴다. 프로필은 해당 기기·렌즈에서 룩 적용 전에 한 번만 적용한다. 규격 변경 시 양쪽 프로토콜 버전과 연결·24패치 결과를 확인한다.

## 도시 룩 변경 전달 예시

아래는 기존 Lisbon → Porto 통합을 예로 든 전달 양식이다. 실제 요청에는 요청 ID와 CAM 기준 커밋을 적고, 수신 앱마다 재생성 필요 여부와 실행 결과를 구분한다.

| 전달 항목 | 예시 |
|---|---|
| 표시명과 ID | Lisbon (`shotguide-lisbon_polaroid`) → Porto (`shotguide-porto_film`) |
| 영상·성능 | Porto는 사진 전용도 고성능 전용도 아니므로 기본 영상 목록에 포함한다. |
| 이전 ID 호환 | CAM의 `CameraLUTPresets.currentIdentifier`가 이전 ID를 Porto로 변환한다. Filter는 저장된 선택과 이전 QR의 복원 여부를 각각 확인한다. |
| Filter | `Shared/base-looks.json`에 이전 ID가 남았거나 Porto가 없으면 재생성한다. |
| Color | `LookPalette.json`에 이전 ID가 남았거나 Porto가 없거나 색 계산이 바뀌면 재생성한다. 새 QR에는 Porto ID를 쓴다. |
| 회신 | 각 앱의 기준 버전, 재생성 여부와 이유, ID 차집합, 실제 복원 결과와 미확인 범위를 보낸다. |

## 다섯 앱이 영상을 주고받을 때

- CAM은 촬영 원본과 처리본을 구분한다. 사진 보관함의 촬영 시각과 원본 파일명으로 찾는다. 일반 영상이 모두 Multi Photo의 BOKKI CAM 앨범에 들어간다고 가정하지 않는다. QuickTime software의 `BOKKI CAM ` 접두어와 capture JSON은 출처를 추정할 때만 쓴다.
- Encoder 공용 코어의 `VideoEncoding.captureFields`로 최대 65,536바이트의 문자열 JSON을 해석한다. 중복 키와 중복 capture 항목은 복원에서 제외한다. 무변환 복사에서는 촬영 태그와 원래 샘플 간격을 유지한다. 단일 소스 재렌더는 `renderedCameraMetadata`로 원본 전용 표시를 제거하고 처리된 룩과 QR, 보정 상태를 구분한다. 합성 여부와 보정 프로필의 유효성은 호출 앱이 결정한다.
- Chart→Filter 연결은 영상 선택기만 연다. 사용자가 선택한 영상을 수동 저장하며 QR에 영상이나 파일 경로를 넣지 않는다.
- Color(Chart)의 룩 미리보기는 Display P3 8비트 목표색이다. 중립 측정에는 별도의 `cc24_after2014` 기준표를 쓴다. QR의 P3/A6는 기종이며 출력 색공간을 뜻하지 않는다. M의 기종별 D-Log M 입력 변환과 N의 변환 생략을 구분한다.
- Filter에서 QR로 처리한 영상은 `mdta/com.bokki.look.applied`에 UTF-8 문자열 `1`을 쓴다. 재가져올 때 QR 재처리만 막는다. Log 변환 후 Rec.709 출력은 원본 HDR 유지와 다른 경로다.
- Editor는 단일 소스 무변환 컷에서 트랙의 색 원색·전달 함수·행렬·범위·방향과 두 독립 표식을 대조한다. 서로 다른 소스를 합칠 때 첫 클립의 QR·보정·룩·출처 정보를 전체 결과에 복사하지 않는다. 위치 정보는 출처 판별에 필요하지 않다.
- `mdta/com.bokki.colorreference`의 JSON `appliedToPixels=true`는 렌즈 보정을 다시 하지 말라는 의미다. false는 보정이 픽셀에 반영되지 않았다는 의미다. 부분 보정·복수 카메라 합성은 단일 행렬로 표현할 수 없다. 태그 유실은 미적용의 증거가 아니다.

### CAM 룩 레시피 v1

HEIC/JPEG는 EXIF UserComment의 세미콜론 구분 필드, MOV는 `mdta/com.taption.shotguide.capture` JSON의 문자열 값을 사용한다. 예시는 `lutRecipeVersion=1;lutIdentifier=shotguide-golden_years_film;lutIntensity=0.8;lutScope=full_frame;lutApplied=0`이다.

- 단일 전체 화면 도시 룩, 지원 ID, 유한한 강도 0 초과 1 이하, 명시적 `lutApplied=0`인 원본만 편집 가능한 복원 후보다. `1`은 처리본이고 다시 적용하지 않는다. 누락·구버전·부분 적용·중복 키·표식 간 충돌 시 자동 적용하지 않는다. 재인코딩으로 픽셀이 달라진 결과에 원본의 0을 물려주지 않는다.
- CAM은 단일 사진 지연 저장 경로에서 원본의 무손실 메타데이터 복사가 실패하면 기존 파일을 보존한다. 처리본과 전체 화면 LUT 후처리 영상은 적용 표시를 쓴다. 단일 영상의 실시간 그레이더가 구성되면 그 출력에 1을 쓴다. Dual Aspect는 해당 패스에서 실제 전체 화면 룩을 렌더한 경우만 1을 쓴다. 선택값만으로 0이나 1을 만들지 않는다. Horizon의 실시간 룩과 별도 원본을 함께 저장하는 경로는 각각 1과 0을 쓴다. RAW 현상 레시피와 Live Photo 쌍은 이 사진 규격에서 제외한다.

### Natural 현상 결과와 DNG

Natural 결과의 EXIF UserComment는 `bokki-recipe:` 뒤에 [RawDevelopRecipe](../Packages/CameraContracts/Sources/CameraContracts/RawDevelopRecipe.swift) JSON을 붙인다. 현상 때 결정한 엔진·노출·스택·촬영 키를 저장 단계에서도 유지한다. CAM은 일반 촬영 설명과 센서 값을 JSON 안의 선택 문자열 `camFields`에 넣는다. 전체 JSON이 16,384바이트를 넘으면 이 부가 필드를 생략한다.

단일 전체 화면 도시 룩을 처리본에 적용했을 때만 `lut`와 `lutAmount`를 함께 기록한다. 이 값은 동일한 촬영 키로 유일하게 연결되는 DNG를 다시 현상할 때 쓴다. 이미 현상된 HEIC·JPEG에 룩을 덧입히지 않는다. 키가 비었거나 여러 원본이 일치하면 자동 연결하지 않는다. 한 DNG에 기본 현상본과 룩 처리본을 함께 가져와 같은 키의 레시피가 서로 다르면 모든 파일을 유지하고 가져온 순서에 따라 룩을 선택하지 않는다. 일반 사진의 `lutApplied=0`과 RAW 현상 레시피를 구분한다.

### 단일 소스 컷 비교

`python3 -B Scripts/check_bokki_video.py 입력.mov 출력.mov`로 로컬 MOV/MP4 한 쌍을 읽는다. ffprobe가 필요하다. 종료 코드 0은 비교한 항목에 차이가 없음, 1은 차이 발견, 2는 조회 불가다. 양쪽에 없는 태그는 보존 여부를 판정할 수 없다. 평균 FPS는 컷 위치에 따라 달라질 수 있어 참고용으로 출력한다. 파일 전체 무변환 복사에만 `--whole-copy`를 추가한다. 영상 패킷 개수·디코드 순서·첫 영상 PTS 기준 표시 시각·제공되는 디코드 시각·지속 시간·SHA-256을 대조한다. 각 오디오 트랙은 순서·코덱·표본율·채널·첫 영상 PTS 대비 시각·길이·패킷 해시·시작 및 끝에서 제외하는 샘플 수를 대조한다. 시간 단위가 달라도 같은 유리수면 통과한다. 컨테이너 변경으로 압축 패킷 표현이 바뀌면 차이로 보고한다. 재생 시 체감 동기·화질·HDR 표시·색 변환이나 여러 원본을 섞은 결과는 별도로 검증한다.

## BOKKI Creator 로컬 프로젝트 v1

CAM → Editor·Filter·Encoder의 프로젝트 참조 파일이다. Chart는 선택한 룩의 QR과 기준표만 제공하며 전체 프로젝트에 일괄 적용하지 않는다.

- CAM의 플로팅 설정에서 `General → Projects`를 연다. `New Project`로 만든 프로젝트는 전환할 때까지 선택된다. `Always Ask`는 촬영 후 선택하고, `Date Range`의 첫날과 마지막 날은 모두 포함한다. 설정 이전의 사진 보관함은 검색하지 않는다. 지연 저장은 저장 완료 시각과 무관하게 촬영 당시의 규칙을 적용한다. 저장 복구 시 이미 확인한 사진·영상 참조를 재사용하고 같은 식별자는 한 번만 포함한다. 한 프로젝트의 파일이 손상됐거나 외부에서 더 최근에 수정된 경우 그 파일을 보호하며 나머지는 계속 게시한다.
- 기본 위치는 파일 앱의 `나의 iPhone/iPad → BOKKI CAM → BOKKI Creator`다. 다른 앱은 해당 폴더를 한 번 선택해 연결한다. CAM에서 다른 로컬 폴더를 지정하면 그 안에 `BOKKI Creator`를 만들며 같은 이름의 폴더를 선택하면 바로 사용한다. 위치 변경 후 이전 사본은 유지된다. 프로젝트 파일만 따로 열 수도 있다.
- 파일 이름은 `<UUID>.bokkicreator`, 형식은 `com.bokki.creator.project`(public.json)다. CAM이 단독 작성하고 나머지 앱은 읽기만 한다. 같은 ID의 변경은 `updatedAt`으로 판별한다. 직접 열기 주소는 `bokkieditor://creator/<UUID>`, `bokkifilter://creator/<UUID>`, `bokkiencoder://creator/<UUID>`다. 앱 설치 여부는 해당 스킴을 열 수 있는지만 확인한다.
- JSON 루트는 `version`(1), `id`(UUID), `name`(1~100자), `updatedAt`(Unix 초), `assets` 배열이다. 파일당 16 MiB, 50,000항목까지 지원한다. 항목은 `localIdentifier`, `kind`(photo/video), `capturedAt`(Unix 초), `duration`(초), `role`(primary/original/processed)이다. 식별자는 비어 있지 않은 UTF-8 512바이트 이하로, 공백·제어문자·콜론 및 `bokki-` 접두사를 제외한다. 같은 식별자가 서로 다른 내용을 가지면 수신을 중단한다. 수신 시 `updatedAt`과 `capturedAt` 절댓값은 253402300800 미만, `duration`은 0 이상 864000 미만이다. CAM의 대기열은 초 미만 시각을 별도 보존하고 이전 대기열은 종전 시각을 사용한다. 단일 사진의 derivative:standard는 processed로 내보낸다. role로 룩 적용을 추정하지 않는다. 위치·미디어·촬영 규칙·폴더 접근 권한은 내보내지 않는다.
- 동일 기기 Photos에 접근할 수 있어야 한다. 다른 기기의 로컬 ID 매칭, 클라우드 동기화, 원본 자동 복사는 지원 범위 밖이다. 프로젝트 파일에 촬영 시각과 참조가 있으므로 실제 사용자 파일을 개발 세션에 전송하지 않는다.
- Editor는 촬영 시각순으로 영상을 이어 붙인다. 같은 종류와 밀리초에 원본·처리본이 정확히 한 쌍이면 처리본을 우선한다. 사진은 촬영 구간 또는 가장 가까운 영상에 1초 오버레이하며 남은 길이가 부족하면 영상 안으로 당긴다. 1초보다 짧거나 사진이 몰려 자리가 없을 때는 영상 길이 안으로 제한한다. 사진만 있을 때는 촬영순으로 배치하며 사진 제외를 선택할 수 있다. 기존 수동 편집은 유지한다.
