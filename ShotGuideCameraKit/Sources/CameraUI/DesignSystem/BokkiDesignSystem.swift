import SwiftUI

// MARK: - BOKKI CAM 디자인 시스템
//
// 규격 문서: docs/design-system.md
// 회귀 검사: ShotGuideCameraKit/Tests/CameraUITests/BokkiDesignSystemTests.swift
//
// 적용 범위
// - 촬영 화면 크롬(상단 액션·모드 선택·셔터·상태 표시), 설정 패널, 프리뷰 오버레이,
//   라이드 HUD, 라이브러리 브라우저.
// - 적용 제외: LUT가 적용된 결과 이미지 자체, 사용자가 올린 오버레이 사진(콘텐츠),
//   영상 합성 결과물. 이들은 색 관리 대상이지 UI 토큰 대상이 아니다.
//
// 운영 원칙
// 1. 화면 코드에서 색·글꼴·간격을 직접 쓰지 않는다.
// 2. 새 값이 필요하면 토큰을 늘리기 전에 기존 토큰 조합으로 표현할 수 있는지 먼저 본다.
// 3. 값을 바꾸면 `BokkiDesignSystemTests`와 이 문서의 표를 같은 커밋에서 갱신한다.
//
// 색 정책
// - 앱 크롬은 다크 고정이다. 촬영 화면은 항상 프리뷰 위에 얹히고, 라이트 크롬은
//   밝은 장면에서 대비를 잃는다. `BokkiSemanticColor.light` 값은 설정 문서·지원 사이트·
//   마케팅처럼 흰 배경을 쓰는 표면을 위한 것이다.

public enum BokkiDesignSystem {
    /// 토큰 규격 버전. 토큰 값을 바꾸면 올린다.
    public static let version = "1.0.0"

    /// 규격 문서 경로(저장소 루트 기준).
    public static let specificationDocument = "docs/design-system.md"

    /// 앱 크롬의 색 스킴. 라이트 스킴은 문서·사이트 전용이다.
    public static let chromeScheme: BokkiColorScheme = .dark

    /// 토큰 이름 목록. 로그·문서에서 키로 쓴다.
    public static var tokenNames: [String] {
        BokkiColors.all.map(\.name)
    }
}
