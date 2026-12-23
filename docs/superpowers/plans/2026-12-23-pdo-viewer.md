# PDO Viewer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans. Steps use checkbox (`- [ ]`) syntax.

**Goal:** `.pdo` 파일을 Mac에서 열어 3D, 전개도, 조립 단계를 보고 1:1로 인쇄하는 뷰어.

**Architecture:** UI 없는 `PDOKit`이 파일을 읽어 문서 모델, 페이지 배치, 조립 단계를 만든다. `PDORender`가 전개도를
Core Graphics로 그리며 화면·PDF·인쇄가 이 코드를 함께 쓴다. `PDOViewer` 앱이 둘을 SwiftUI/SceneKit로 묶는다.

**Tech Stack:** Swift 5.9+, SwiftPM, SwiftUI, SceneKit, Core Graphics, Compression, Swift Testing. 외부 의존성 없음.

**Spec:** docs/superpowers/specs/2026-12-23-pdo-viewer-design.md

## Global Constraints

- macOS 13 이상. Xcode 없이 Command Line Tools만으로 빌드와 테스트가 돼야 한다.
- 제3자 `.pdo`는 커밋하지 않는다. GPL 구현의 코드를 복사하지 않는다.
- 쓰기, 편집, 잠금 해제 기능을 넣지 않는다.
- 지원하지 않거나 일부만 읽은 상태는 오류 또는 `warnings`로 드러낸다.
- UI 문자열은 한국어와 영어.

## Review Focus

- 잘린 파일이나 비정상 개수 값: 크래시나 거대한 메모리 할당 없이 오류 (Task 1).
- 범위를 벗어난 면·꼭짓점·부품 인덱스: 해당 항목만 빼고 경고 (Task 1).
- 전개도가 없는 PDO: 3D만 보이고 이유를 안내 (Task 1, 4).
- 부품 2,000개 이상인 파일: 멈추지 않고 열리고 단계 이동이 즉시 됨 (Task 3, 4).
- 연결 변이 0개인 파일: 조립 모드가 부품별 단계로 동작하고 연결 정보 없음을 표시 (Task 3).

## Tasks

### Task 1: PDOKit 파서
Files: `Package.swift`, `Sources/PDOKit/{BinaryReader,PDODocument,PDOParser}.swift`, `Sources/pdoinfo/main.swift`,
`Tests/PDOKitTests/{PDOBuilder,ParserTests}.swift`
Produces: `PDOParser.parse(_ data: Data) throws -> PDODocument`, `PDOError` (`notPDO`, `unsupportedVersion(Int)`,
`corrupt(offset:reason:)`), `PDODocument` (`version`, `lock`, `objects`, `materials`, `unfold?`, `settings`, `warnings`).
- [x] 테스트: V4/V5/V6 왕복, 문자 이동 키, 텍스처 압축 해제, 매 위치에서 자른 파일이 모두 오류, 잘못된 인덱스 경고, 버전 7 거부
- [x] 구현, 로컬 샘플 19개가 남는 바이트 0으로 끝나는지 확인, 커밋

### Task 2: 전개도 그리기와 PDF
Files: `Sources/PDOKit/PageLayout.swift`, `Sources/PDORender/{PatternRenderer,PDFExporter}.swift`, `Tests/PDORenderTests/*`
Produces: `PageLayout(document:)` (`columns`, `rows`, `pages`), `PatternRenderer.draw(page:in:options:)`, `PDFExporter.data(for:)`
- [x] 테스트: 용지 크기, 1:1 배율(100mm 선 = 283.46pt), 산/골 판정, 페이지 수
- [x] 구현, 짝 PDF와 페이지 수·모양 비교, 커밋

### Task 3: 조립 단계
Files: `Sources/PDOKit/Assembly.swift`, `Tests/PDOKitTests/AssemblyTests.swift`
Produces: `AssemblyPlan(document:)` (`groups`, `steps`), `AssemblyStep` (`part`, `groupIndex`, `joins: [Join]`),
`Join` (`number`, `edge`, `partA`, `partB`)
- [x] 테스트: 모든 부품이 정확히 한 번 등장, 덩어리 안에서 첫 단계 외에는 이미 붙인 부품과 연결, 연결 0개, 끊어진 덩어리
- [x] 구현, 부품 2,181개 파일에서 1초 이내, 커밋 (안쪽부터 쌓는 순서를 넣은 뒤로는 여는 데 약 3초)

### Task 4: 앱
Files: `Sources/PDOViewer/*`, `Sources/PDOViewer/Resources/{ko,en}.lproj/Localizable.strings`
- [x] 열기(메뉴·드래그·Finder), 3D, 전개도, 양방향 선택, 조립 모드, PDF 저장, 인쇄, 경고 표시
- [x] 실제 파일로 실행해 화면 확인, 커밋

### Task 5: 배포 준비
Files: `scripts/build-app.sh`, `README.md`, `README.en.md`, `LICENSE`, `.github/workflows/ci.yml`
- [x] 앱 번들(파일 연결 포함)과 zip 생성, 새로 푼 앱이 열리는지 확인, 독립 리뷰, 커밋
- [ ] GitHub 공개는 계정 확인 후

### Task 6: 안쪽부터 쌓는 순서와 조립 설명서 (2026-12-23 추가)

**Files:** `Sources/PDOKit/Nesting.swift`, `Clustering.swift`, `Assembly.swift`, `Sources/PDOGuide/*`

- [x] 순서: 상자 속 상자, 뚜껑 열린 상자, 중심에 붙는 작은 덩어리, 닫히기 전에 넣을 것. 파일 순서·크기·방향이 달라도 같은 결과
- [x] 설명서 PDF, 옵션 파일(없는 이름은 오류), 취소와 진행 표시, 앱 버튼
- [x] 독립 리뷰(e802a4b)에서 나온 문제 수정과 테스트 추가
- [x] 바뀐 부분의 독립 리뷰 (지적 5건과 UX 지적을 고치고 다시 확인)
