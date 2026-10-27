# VOICEISO1027 — 마이크 인핸스드 아이디어와 노이즈 캔슬링 적용

요청(2026-10-27): 마이크 인핸스드 모드 아이디어를 찾아서(논문·오픈소스) 적용하고, 노이즈 캔슬링 아이디어도 도출해 적용한다.

대표님 결정:
- **애플 음성 분리 후처리**를 쓴다.
- **인핸스드 마이크일 때 자동**으로 적용한다.
- **원본은 보존**한다.

## 1. 현재 인핸스드 마이크가 이미 하는 것 (코드 확인)

`ShotGuide/CaptureMicrophoneConfiguration.swift`:
- 앞·뒤 내장 마이크 쌍을 쓸 수 있으면 자동으로 인핸스드 경로가 된다(`MicrophoneRoutePolicy.enhancedInputs`). 사용자 토글은 없다.
- 적용되는 내용:
  - `multichannelAudioMode = .stereo` 스테레오 녹음
  - 바람 소리 제거 `isWindNoiseRemovalEnabled`
  - iOS 26.4 이상에서 오디오 줌 `isAudioZoomEnabled`

## 2. 적용한 것 — Apple 음성 분리 후처리

- **무엇**: `AUSoundIsolation`(AudioToolbox, iOS 16 이상). iOS 18 이상에서 제공되는 `HighQualityVoice` 모델을 쓴다. 기기 안의 ML로 목소리만 남긴다.
- **언제**: 다음 조건을 모두 만족하는 테이크에 자동으로 적용한다.
  - Video 모드, 단일 카메라, 오디오 포함
  - 인핸스드 경로가 실제로 적용됨
  - AirPods 오디오 계획이 없음
  - 별도 오디오 믹스 계획이 없음
  - AirPods·믹스 테이크는 나중에 오디오가 다시 교체되므로 제외했다.
- **어디서**: 저장 후 백그라운드 처리 큐(`DeferredCaptureProcessing.processVideoStages`)에 `.voice` 단계를 새로 넣었다. 위치는 노이즈 제거(denoise) 다음, LUT 앞이다.
  - **촬영 속도에는 영향이 없다.**
  - 실패하면 기존 denoise 규칙과 같이 원본을 보존하고 재시도한다.
  - 진단 이벤트: `voice_isolation_failed_original_preserved`
- **처리 방식** (`Packages/CameraQualityKit/Sources/CameraMediaProcessing/VoiceIsolationProcessor.swift`):
  1. 오디오 트랙을 48 kHz float로 디코드한다(채널은 최대 2).
  2. `AVAudioEngine` 오프라인 수동 렌더링으로 스트리밍 처리한다. 긴 테이크도 메모리에 다 올리지 않는다.
  3. AU 지연만큼 앞부분을 잘라내고, 끝은 무음을 넣어 밀어낸다. 그래서 영상 싱크가 유지된다.
  4. AAC로 저장한 뒤, 기존 `VideoAudioPassthroughMuxer.replaceAudio`로 오디오만 교체한다. 영상 패킷은 재인코딩 없이 그대로 복사한다.
- **원본 보존**: 손대지 않은 원본 오디오를 `Application Support/ShotGuide/OriginalAudio/<jobID>-<target>.m4a`에 남긴다. 작업 디렉터리 밖에 두므로 작업이 정리돼도 남는다.
- **화면 표시**: 처리 큐 항목에 "Isolate voice" 작업명이 나온다(`camera.processing.operation.voiceIsolation`). 새 컨트롤은 추가하지 않았다.
- **진단**: `single_video_save_plan`에 `voice_isolation` 필드를 추가했다.
- **테스트**: `VoiceIsolationProcessorTests` 2건. macOS에서 실제 AU가 동작했고(스킵 아님), 2초 입력의 출력 길이가 ±50 ms 안에 들어왔다. 오디오가 없는 입력은 거부한다.

## 3. 조사한 아이디어 — 논문·오픈소스·애플 API

| 후보 | 근거 | 장점 | 단점 / 판단 |
|---|---|---|---|
| **AUSoundIsolation (채택)** | SDK `AUComponent.h`, `AudioUnitParameters.h` | 음질이 높고 기기 안에서 처리한다. 라이선스 문제가 없다 | 실시간이 아니라 후처리다. 음성 외의 소리(음악, 환경음)도 줄인다 |
| **AUAudioMix** (iOS 26) | SDK `AudioUnitParameters.h`: Cinematic / Studio / In-Frame 스타일, `RemixAmount` | 애플 카메라의 "오디오 믹스"와 같은 계열이다. 목소리와 배경을 비율로 조절할 수 있다 | FOA(앰비소닉) 녹음과 공간 오디오 메타데이터가 필요하다. Video 모드는 현재 스테레오다. **다음 후보** |
| RNNoise | Valin, *A Hybrid DSP/Deep Learning Approach to Real-Time Full-Band Speech Enhancement*, MMSP 2018. [arXiv:1709.08243](https://arxiv.org/abs/1709.08243), BSD C 구현([포스터](https://jmvalin.ca/slides/mmsp2018_poster.pdf)) | 48 kHz 실시간, 저전력 | 음질은 애플 ML보다 낮다고 추정한다(미측정). C 라이브러리를 포함해야 한다 |
| DeepFilterNet | Schröter et al., ICASSP 2022. [arXiv:2110.05588](https://export.arxiv.org/abs/2110.05588), 코드 github.com/Rikorose/DeepFilterNet | 낮은 복잡도로 풀밴드 처리, 높은 음질 | Rust와 모델 포함이 필요하다. **라이선스 미확인**(검색 결과에 없었다) |
| 스펙트럼 차감 / MMSE-STSA | Boll 1979(IEEE TASSP 27(2)), Ephraim–Malah 1984(IEEE TASSP 32(6)). 서지는 기억에 의존했고 원문은 열람하지 않았다 | 구현이 단순하고 가볍다 | "뮤지컬 노이즈" 같은 잡음이 생긴다. 품질 면에서 채택하지 않는다 |

## 4. 실기기에서 확인할 것 (미검증)

1. 인핸스드 경로로 Video를 찍은 뒤 처리 큐에 "Isolate voice"가 나타나고 완료되는지
2. Photos 결과물에서 말소리는 남고 환경 소음이 줄었는지, 입 모양과 싱크가 맞는지
3. `OriginalAudio/`에 원본 m4a가 남는지
4. 긴 테이크(10분 이상)의 처리 시간, 메모리, 발열
5. 음악이나 현장음이 중요한 장면에서 원치 않게 소리가 지워지는지. 그런 경우가 있으면 끄는 방법을 정해야 한다(현재는 끄는 컨트롤이 없다)
