import Foundation
import PDOKit

/// All wording of the printed guide.
package struct GuideText: Sendable {
    package let isKorean: Bool
    package init(korean: Bool) { isKorean = korean }

    private func t(_ ko: String, _ en: String) -> String { isKorean ? ko : en }
    private func list(_ n: [Int]) -> String { n.map(String.init).joined(separator: ", ") }

    var subtitle: String { t("조립 설명서", "Assembly guide") }
    var disclaimer: String {
        t("PDO 파일에는 조립 순서가 없습니다. 이 순서는 3D 모델에서 무엇이 안쪽에 있고 무엇이 덮는지 재어 자동으로 만든 제안입니다. 붙이기 전에 풀 없이 한 번 맞춰 보세요.",
          "PDO files contain no building order. This one is a suggestion, worked out by measuring on the 3D model what lies inside and what covers it. Try the fit without glue first.")
    }
    var howToRead: String { t("보는 법", "How to read this guide") }
    func howTo(_ highlight: Highlight) -> [String] {
        isKorean ? [
            "번호 하나가 덩어리 하나입니다. 번호 순서대로 만들면 안쪽부터 바깥쪽으로 쌓입니다.",
            "왼쪽 그림은 오릴 조각, 가운데는 완성된 덩어리, 오른쪽은 들어갈 자리입니다.",
            "같은 색, 같은 숫자끼리 풀로 붙입니다. 숫자는 조각마다 1부터 다시 시작합니다.",
            "\(name(highlight))이 지금 만드는 것입니다. 흐린 회색은 아직 만들지 않은 것입니다.",
            "뒤쪽의 「도면 지도」에서 어느 조각이 몇 번인지 찾을 수 있습니다. 자르기 전에 조각 뒷면에 번호를 적어 두면 편합니다.",
        ] : [
            "Every number is one block. In this order the model grows from the inside to the outside.",
            "Left: the paper part. Middle: the finished block. Right: where it goes.",
            "Glue edges with the same colour and number together. Numbers start again at 1 for every part.",
            "\(name(highlight)) is what you are building now. Pale grey has not been built yet.",
            "The sheet maps at the end show the block number of every part. Write it on the back before cutting.",
        ]
    }
    func counts(sections: Int, blocks: Int, parts: Int, sheets: Int) -> String {
        t("묶음 \(sections)개 · 덩어리 \(blocks)개 · 조각 \(parts)개 · 도면 \(sheets)장",
          "Sections: \(sections) · blocks: \(blocks) · parts: \(parts) · sheets: \(sheets)")
    }
    var overview: String { t("전체 순서", "Order of the sections") }
    func section(_ i: Int) -> String { t("묶음 \(i)", "Section \(i)") }
    func range(_ a: Int, _ b: Int) -> String { t(a == b ? "\(a)번" : "\(a)–\(b)번", a == b ? "Block \(a)" : "Blocks \(a)–\(b)") }
    var exploded: String { t("벌려 본 모습입니다. 숫자가 작을수록 먼저(안쪽), 클수록 나중(바깥쪽)입니다.", "Pulled apart. Low numbers come first (inside), high numbers last (outside).") }
    var done: String { t("완성된 모습", "Finished") }
    /// The file does not say which side is the front.
    func side(back: Bool, known: Bool) -> String {
        known ? (back ? t("뒤에서 본 모습", "Seen from behind") : t("앞에서 본 모습", "Seen from the front"))
            : (back ? t("반대쪽에서 본 모습", "The other side") : t("한쪽에서 본 모습", "One side"))
    }
    func part(_ i: Int, of n: Int) -> String { t("\(n)조각 중 \(i)번째", "Part \(i) of \(n)") }
    func sheet(_ n: Int) -> String { t("도면 \(n)쪽", "Sheet \(n)") }
    var noSheet: String { t("도면 위치 없음", "Not on a sheet") }
    func offSheet(_ n: Int) -> String { t("종이 밖 \(n)쪽 (인쇄 안 됨)", "Off the paper \(n) (not printed)") }
    var cutLine: String { t("자르는 선", "Cut") }
    var mountainLine: String { t("산접기 (볼록하게)", "Mountain fold") }
    var valleyLine: String { t("골접기 (오목하게)", "Valley fold") }
    private func name(_ h: Highlight) -> String {
        switch h {
        case .orange: t("주황색", "Orange")
        case .green: t("연두색", "Green")
        case .pink: t("분홍색", "Pink")
        case .turquoise: t("청록색", "Turquoise")
        }
    }
    var fold: String { t("오려서 접기", "Cut out and fold.") }
    func glueSelf(_ r: String) -> String { t("숫자 \(r): 자기끼리 붙여 닫기", "\(r): close the part on itself") }
    func glueTo(_ r: String, _ name: String) -> String { t("숫자 \(r): \(name) 조각에 붙이기", "\(r): glue to part \(name)") }
    func holds(_ n: [Int]) -> String { t("먼저 만든 \(list(n))번이 이 안에 들어갑니다. 닫기 전에 넣으세요.", "Put \(list(n)) inside before closing this.") }
    func willHold(_ n: [Int]) -> String { t("나중에 \(list(n))번이 이 안에 들어갑니다. 다 닫지 말고 남겨 두세요.", "\(list(n)) will go inside later. Leave this open.") }
    func insertsOf(_ n: [Int]) -> String { t("먼저 만든 \(list(n))번의 일부가 여기에 끼워집니다. 닫기 전에 맞춰 보세요.", "Part of \(list(n)) goes into this. Check the fit before closing.") }
    func willInsert(_ n: [Int]) -> String { t("나중에 \(list(n))번의 일부가 여기에 끼워집니다.", "Part of \(list(n)) will go into this later.") }
    func goesInside(_ n: [Int]) -> String { t("\(list(n))번 안으로 들어갑니다.", "Goes inside \(list(n)).") }
    func pokesInto(_ n: [Int]) -> String { t("일부가 \(list(n))번 안으로 끼워집니다.", "Partly goes into \(list(n)).") }
    var hardToReach: String { t("앞에서 만든 것들에 거의 둘러싸인 자리입니다. 풀칠하기 전에 들어가는지 맞춰 보세요.", "Almost surrounded by what is already built. Check that it goes in before gluing.") }
    func meets(_ n: [Int]) -> String { t("이미 만든 \(list(n))번과 맞닿습니다.", "Meets \(list(n)).") }
    /// Share of a block's surface from which it counts as being inside another, or as pushed into it.
    private static let inside = 0.6, inserted = 0.15

    /// How a block relates to those built before and after it. Important lines are about things that
    /// cannot be made good later.
    package func surroundings(of g: Int, in plan: AssemblyPlan) -> [(line: String, isImportant: Bool)] {
        let group = plan.groups[g]
        var lines: [(line: String, isImportant: Bool)] = []
        func numbers(_ groups: [Int]) -> [Int] { groups.sorted().map { $0 + 1 } }
        let near = plan.groups.indices.filter { plan.groups[$0].sitsIn[g] ?? 0 >= Self.inserted }
        // Two pieces that run through each other count for the one that is further in.
        func deeper(_ a: Int, _ b: Int) -> Bool { (plan.groups[a].sitsIn[b] ?? 0) >= (plan.groups[b].sitsIn[a] ?? 0) }
        let held = near.filter { deeper($0, g) }
        let full = held.filter { plan.groups[$0].sitsIn[g]! >= Self.inside }, partly = held.filter { !full.contains($0) }
        for (groups, before, after) in [(full, holds, willHold), (partly, insertsOf, willInsert)] {
            let built = groups.filter { $0 < g }, later = groups.filter { $0 > g }
            if !built.isEmpty { lines.append((before(numbers(built)), true)) }
            if !later.isEmpty { lines.append((after(numbers(later)), groups == full)) }
        }
        if group.isHardToReach { lines.append((hardToReach, true)) }
        let into = group.sitsIn.filter { $0.value >= Self.inserted && deeper(g, $0.key) }
        let deep = into.filter { $0.value >= Self.inside }.map(\.key), shallow = into.filter { $0.value < Self.inside }.map(\.key)
        if !deep.isEmpty { lines.append((goesInside(numbers(deep)), false)) }
        if !shallow.isEmpty { lines.append((pokesInto(numbers(shallow)), false)) }
        let told = Set(held).union(into.keys)
        let rest = group.touching.filter { $0 < g && !told.contains($0) }
        if !rest.isEmpty { lines.append((meets(numbers(rest)), false)) }
        return lines
    }

    var maps: String { t("도면 지도", "Sheet maps") }
    var mapsNote: String { t("도면의 조각마다 몇 번 덩어리에 쓰이는지 표시했습니다.", "The block number of every part on the pattern.") }
    /// What the builder has to know before relying on the guide.
    func warnings(_ all: [PDOWarning]) -> [String] {
        var lines: [String] = [], unread = 0
        for w in all {
            switch w {
            case .partsOffSheet(let n): lines.append(t("종이 밖에 놓인 조각 \(n)개는 도면을 인쇄해도 나오지 않습니다.", "Parts placed off the paper, which are not printed: \(n)."))
            case .partsWithoutSheet(let n): lines.append(t("조각 \(n)개는 위치 값이 잘못되어 도면에 없습니다.", "Parts at impossible positions, missing from the sheets: \(n)."))
            case .facesWithoutPart(let n): lines.append(t("3D 모델의 면 \(n)개는 도면에 없어 이 설명서에도 없습니다.", "Faces of the model that are not in the pattern, nor in this guide: \(n)."))
            case .unresolvedEdges(let n): lines.append(t("변 \(n)곳은 접는지 붙이는지 파일에서 알 수 없어 번호를 넣지 않았습니다.", "Edges left without a number, because the file does not tell whether to fold or glue them: \(n)."))
            case .guessedTextEncoding: break // only affects names
            default: unread += 1
            }
        }
        if unread > 0 { lines.append(t("파일에 읽지 못한 부분이 있어 빠지거나 다른 곳이 있을 수 있습니다.", "Some of the file could not be read. Something may be missing or different.")) }
        return lines
    }
}
