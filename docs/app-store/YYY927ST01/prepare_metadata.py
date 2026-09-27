"""Prepare reviewable YYY CAM metadata; does not send requests."""
import json
from pathlib import Path
out=Path(__file__).parent
ko={
 'name':'YYY CAM', 'subtitle':'사진과 영상, 나만의 프레임으로',
 'promotionalText':'프레임을 고르고, 구도를 맞추고, 순간을 담으세요. YYY CAM은 사진과 영상 촬영에 필요한 도구를 하나의 카메라에 담았습니다.',
 'description':'''찍고 싶은 장면에 집중하세요.
YYY CAM은 사진과 영상 촬영, 구도 가이드, 카메라 설정을 한곳에서 사용할 수 있는 카메라 앱입니다.

사진과 영상
장면에 맞는 촬영 모드를 선택하고 사진과 영상을 사진 보관함에 저장하세요.

원하는 프레임과 구도
화면 비율과 구도 가이드를 활용해 촬영할 장면을 정리하세요. 프리뷰의 가이드는 촬영 구도를 잡는 데 도움을 줍니다.

여러 시점으로 촬영
지원 기기에서는 멀티카메라 촬영과 화면 속 화면 구성을 활용할 수 있습니다.

촬영에 맞춘 설정
기기와 촬영 모드가 지원하는 해상도, 프레임률, 렌즈 및 오디오 옵션을 선택하세요.

일회성 유료 다운로드 앱입니다.
사용 가능한 카메라, 해상도, 프레임률 및 멀티카메라 조합은 기기와 촬영 모드에 따라 달라집니다.''',
 'keywords':'카메라,사진,영상,동영상,촬영,구도,프레임,멀티카메라,브이로그,렌즈'
}
en={
 'name':'YYY CAM', 'subtitle':'Photo, video & framing tools',
 'promotionalText':'Choose your frame, line up your shot, and capture the moment. YYY CAM brings photo and video tools together in one camera app.',
 'description':'''Focus on the scene you want to capture.
YYY CAM brings photo and video capture, framing guides, and camera settings together in one camera app.

PHOTO AND VIDEO
Choose a capture mode for your scene and save photos and videos to your photo library.

FRAME YOUR SHOT
Use aspect ratios and composition guides to plan your frame. Preview guides help you line up your shot.

CAPTURE MORE PERSPECTIVES
On supported devices, explore multi-camera capture and picture-in-picture layouts.

SET UP YOUR CAPTURE
Choose from the resolution, frame rate, lens, and audio options supported by your device and capture mode.

A one-time paid download.
Available cameras, resolutions, frame rates, and multi-camera combinations vary by device and capture mode.''',
 'keywords':'camera,photo,video,framing,composition,multicam,picture in picture,vlog,lens'
}
for locale,values in [('ko',ko),('en-US',en)]:
 for k,limit in [('name',30),('subtitle',30),('promotionalText',170),('description',4000),('keywords',100)]:
  assert len(values[k])<=limit,(locale,k,len(values[k]))
 (out/(locale+'.json')).write_text(json.dumps(values,ensure_ascii=False,indent=2)+'\n')
 print(locale,{k:len(v) for k,v in values.items()})
