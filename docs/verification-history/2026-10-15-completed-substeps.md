# ALLPD1015B 완료 하위 단계 이력

2026-10-15 temp에서 이동한 당시 완료 근거입니다. 요청 전체 또는 현재 버전의 실기기 통과를 뜻하지 않습니다. 미완료 수락은 temp에 유지합니다.
## STBAUT1011 — 손떨림 방지 통합·Auto 미리보기 지연 개선

- 완료 근거: 호스트43 및18 native21개 고유 검사(22실행) PASS,4K30 HEVC/AAC3개 전체 decode PASS. 최종 Release167.041초/551source drift0/서명 PASS, 아이폰18 설치·검사 인자 없는 일반 실행 PID48752·화면 확인 PASS. 설정 의미/mode bytes·기존 큐·파일 내용 metadata 변경/삭제0. `test.md` STBAUT1011 및 `/private/tmp/SG2801-devlogs/STBAUT1011/verification.json`·`commands.txt`.

## PRVCRS1003 — TestFlight12 미리보기 연결 SIGABRT

- 해결 완료: SingleCameraNativePreviewBinding revision 및 SingleCameraSessionRuntime registry, actor만 attach/detach·ready/current identity 검사, retirement 전 모든 layer detach, stale generation/queued bind 차단. GuideEditor도 owner callback 연결. 같은 settled session warm은 setSession 재대입 없음.
- 검증 완료: 최종11/iOS27.0.1 native24PASS/0FAIL/0SKIP(미리보기/lifecycle12+기존 인물/settings12), 실제 카메라 input/preview 시작·retirement4회1.4926s·setter_main=false. Debug TEST BUILD/BUILD·설치/apps·인자 없는 정상 실행PID2126. 실제 production actor attached/current=true 및250/1000/3000ms previewing/running/connection enabled 로그 확인.

## PORMAT1003 — 인물 미리보기 배경 섬·거친 경계

- 해결 완료: 인물 live는 depth 단독 우선 경로를 우회하고512px 이하·열/저전력 cadence의 balanced Vision, 인물 still은 matte→accurate Vision·사람 미검출 원본 유지. 공통 renderer에 background-only normalized convolution·작은 feather/clamp, 실패/off/실제 적용 상태 표시 분리. generic LUT/video depth/fast 정책과 기존 PORFIX·설정/원본/Photos 보존.
- 검증 완료: CameraQualityKit79PASS,11 native12PASS/0FAIL/0SKIP(JPEG/HEIF·depth holes+no person 원본·외부 사용자 화면 crop의 실제 Vision 및 HDR/alpha·이전 PORFIX/인물 설정). Debug TEST BUILD/BUILD 성공·11 개발앱1.0.2(12) 설치/readback·인자 없는 정상 실행PID2077. 383×512 fixture의 balanced warm20.1~26.4ms·render 평균10.50ms; 실제 전체 camera FPS/장시간 thermal 개선률은 미측정.

## PORFIX1003 — 인물 사진 저장본의 검은 얼룩·회색 손상

- 해결 완료: confidence 대비 조절 제거·[0,1] clamp, High-key Mono 효과 유지. oriented matte가 실제 PNG 직렬화됐는지 진단값 정정. 새 package3/app3 회귀 및 독립 read-only 리뷰 완료. 원본/Photos·효과 강도·사용자 설정 보존.
- 검증 완료: CameraQualityKit 전체72PASS, iPhone11 native8PASS·0FAIL·0SKIP(JPEG/HEIF 암부·EXIF/matte 정렬·natural 원본 byte·기존 인물/Photo 설정 격리). Debug TEST BUILD/BUILD 성공·11 개발앱1.0.2(12) 설치/readback·인자 없는 정상 실행PID2017. 실제 사람 재촬영은 실행하지 않음.

## PRMJMP1003 — 프롬프터 맨 위·맨 아래 위치 이동

- 검증 완료: package24/24·simulator UI3/3 PASS·skip0. portrait/landscapeLeft/landscapeRight 위치/크기, 정지·재생·완료 seek/타이머 정지/선택 줄 재개 및 양쪽 위/아래·karaoke pause·중앙 읽기/키보드 회귀. simulator/native Debug 성공·11 개발앱1.0.2(11) 설치/readback·정상 실행PID1901. 소스 SHA 일치.

## BUBCTR1003 — 버블 중앙 일회 진동만 유지

- 구현 완료:pulse action/간격/상태·transient pattern/player 삭제, 모든 모드 공유 driver의 양축 precise center에서0.5초1회. 중앙 유지/잡음 무반복·release 이탈 후 재진입 재무장, freshness/전환 중단·녹음 보호 유지.
- 검증 완료:package13/13·11 native14/14 PASS·skip0.202 off-center driver 입력 무재생, 실제Taptic+mic frames4,800→33,600·allow false→true·center completion0.614206초(엔진 시작/callback 포함) 및 category/mode/route 유지. 최종 Debug 성공·6source SHA 일치·diff check PASS,11 개발앱1.0.2(11) 설치/readback·인자 없는 정상 실행pid1880.

## BGGPU1003A — 백그라운드 합성 GPU 권한 연결

- 구현 완료: signed entitlement true 추가·기존 ASC API를 Xcode 자동 프로비저닝에 연결해 Apple GPU 포함 profile 발급. Debug/Release profile+binary GPU=true readback. 기존 GPU resource 요청/영속 선택/renderer 및 미지원·거절 CPU fallback 보존. 런타임 사용자 허용 팝업 대상이 아님.
- 검증 완료:11 native4/4 PASS·skip0. 현 OS supportedGPU=false, genuine CPU continued accepted→started→renderer CPU→completed/Photos1 및 320x240@30/2초, 동적PIP/HUD·HDRMain10HLG·오디오packet 회귀. Debug/Release 성공·plist lint·source hash 일치·diff check 기록.11 개발앱1.0.2(11) 설치/readback·인자 없는 정상 실행pid1835 확인.

## HUDSPD1003 — 속도 감응형 HUD 지도

- 검증 완료: package8/8, simulator16/16, iPhone11 final17/17 PASS·skip0. 실제 MapLibre preview/PNG camera/readback·projection·도로·cache·나침반/표식·GPS gap/복구 통과. 최종 Debug 성공·source hash unchanged·diff check 기록.11 개발 앱1.0.2(11) 설치/버전/readback·인자 없는 정상 실행pid1809 확인.

## PORTRA1003 — 인물 모드 특화 기능

- 검증 완료: package22/22, simulator 앱8/8 및 UI1/1, 11 앱 unit8/8 PASS. 최종 simulator/native Debug 성공·diff check PASS. 양쪽 개발 앱1.0.2(11) 설치/버전 readback,11 인자 없는 정상 실행. 근거 test.md PORTRA1003 및 /private/tmp/SG2801-devlogs/PORTRA1003/accepted-results.json.

## PRMKAR1003 — Studio 글자당 시간·가사 프롬프터 및 녹화 카운트다운

- 검증 완료: package24/24, simulator helper5/5, 최종 reader UI4/4 PASS(세 방향5줄·swipe·중앙·양쪽 버튼·가사 pause·3/2/1·실패 정지), 변경 없는 설정/배치/keyboard 통과4개 재사용. 11/18 native 각각6/6 및18 실제 reader UI1/1 PASS. Debug TEST BUILD SUCCEEDED, 양쪽 개발앱1.0.2(11) 설치·버전/readback·인자 없는 정상 실행 성공.

## MICNAM1003 — 남는 마이크 Unused 표시 이름 변경

- 검증 완료: 기존 simulator UI1/1 PASS·skip0·Front/Rear/Aux 실제 화면/3 lane 비겹침 확인. Debug simulator/native 성공, git diff --check PASS. 11/18 개발 앱1.0.2(11) 설치/readback, 11 일반 실행 pid1552/process 확인.

## BUBHAP1003 — 모든 모드 버블 중앙 접근 진동

- 검증 완료: 동일 package source13/13, 최종 simulator11PASS·3hardwareSKIP·0FAIL/총14, 11 actual hardware+microphone native14/14 PASS·skip0. mic allowed false→true·center 직전4,800→완료33,600 frames. 최종 Debug TEST BUILD SUCCEEDED 및11/18 개발 앱1.0.2(11) 설치/readback, 11 정상 실행 pid1537/process 확인.

## HUDINT1004 — 실제 HUD 위젯 제스처·회전·저장 배치 비교

- 완료 근거:11 actual UI1PASS·18 actual UI2PASS. 두 기기 상/중/하 drag·resize·outside commit·모드 왕복 보존과18 사용자 수동 landscape capture pose를 확인했다. native r4 각29PASS/r5 각30PASS, 최종 r6 saved-text/date 대상검사 각2PASS.390pt 기준 renderer zoom·SDK min/max·radar 보정·V7 cache와 production footer intrinsic 폭320→321.333 문제를 수정했다. 같은 종횡비의 폭별 SDK corner/radar 일치이며 실제 GPS/서로 다른 종횡비의 완전 지리 일치로 확대하지 않는다.

## ACTLAT1006 — 액션 모드 미리보기 지연 최적화

- 완료 근거: r5 host11PASS, build40.635초·source417 SHA drift0. iPhone11 benchmark1PASS+MultiCam 전환1PASS/FAIL0/SKIP0. Video1579~1580→77.749ms, Creator1579.058→77.797ms, Enhanced1581.328→77.683ms(각약95.08% 감소, 각60/60/63sample). High recording active3 유지·HEVC1920×1080 실제3파일 전체 decode PASS, 일반/Creator 약29.984fps·Enhanced29.665fps. generation 재구성·proxy 제거 때 connection/frames 유지. 테스트 전후 prefs/mode 의미 변화0,11 일반 실행 복귀. Photos 생성/삭제0.

## OMNASP1009 — 실제 옴니 On/Off 촬영·소리 수락 대기

- 완료 근거: 호스트15PASS와 아이폰11 native11PASS. 통제 입력의 세로 저장 비율/원형 shape, AAC callback 순서 동등성, 기존 stereo·pause·외부 입력·실패/덮어쓰기 보호를 확인했습니다. 원본 audio의 10ms 경계 특성과 기존 엔진의 재현 실패→수정 후 통과를 보존합니다. 야외 노이즈 전체 해소나 실제 카메라 촬영 통과로 확대하지 않습니다.

## MCROTA1009 — 멀티카메라 Auto 가로 회전 남은 실기기 수락

- 완료 근거: 2026-10-09 22:00 KST signed source515/drift0, host3PASS, 아이폰18 native6PASS/240sensor rows, 검사 metadata actor 수정 후 해당 capture fixture1PASS 재검사, 최종 실제 카메라8MOV의 가로/세로·30fps·decode8PASS.18 개발 빌드 BOKKI CAM1.0.3(18) 설치/readback·양 preferences/mode-settings 의미 및 기존 원본/큐 metadata 변경0·삭제0. test.md MCROTA1009와 verification.json이 근거입니다.

## IP11MD1010 — 아이폰11 사진 계열에서 영상 모드 전환 불가: 실제11 버튼 수락 대기

- 구현 완료: Auto 지원 알고리즘을 실제 비용으로 선택하고 scan/cache/retained/final 적용 뒤 비용 검사. 센서·해상도·FPS/HDR·명시 선택 유지,미지원 조합의 Off 대체 없음.44pt/zIndex UI 실험은 효과가 없어 원복했다.
- 검증 완료: exact host5PASS,11/18 actual native 각각2PASS(4K30 Auto cold/warm·동일 센서/fallback=false 및 안정화 회귀),18-ui-r6 실제12버튼 전환/ready/idle/양 native pane 접근1PASS.11 Auto preferred/active2·cost1.0,18 native Auto(-1)·active3/5·cost0.5. 최종 signed build35.301초/source534 drift0·두 BOKKI CAM1.0.3(18) 설치/readback·test 인자 없는 normal launch exit0.11 일반 Photo/single ready·busy=false를 확인했다.

## OMNNS1010A — 옴니 마이크 주변 소음 처리 개선·실환경 수락 대기

- 완료근거: noise core host16PASS·합성말소리 SNR+4.845dB·noise-only -13.211dB,최종양native각14PASS/통제잡음AAC -14.225dB·3입력10ms Debug p95는11 3.588ms/18 1.415ms다.11 초반FPS 수정은 OMNFR1010A에서완료됐고최종양FHD/4K×Omni On/Off8take·독립decode·개발앱설치1.0.3(20)/일반실행/설정·기존원본·큐 metadata 보존까지통과했다. 세부완료증거는test.md OMNFR1010A/OMNNS1010A에있다.

