import AppKit
import CompassClient
import CompassCore
import SwiftUI

// Decorative art for the onboarding sky band.
// All of it is hidden from VoiceOver; every fact it shows is also in text.

private let paper = Color(nsColor: NSColor(hex: 0xFFFFFF))
private let paperInk = Color(nsColor: NSColor(hex: 0x15171C))
private let paperInk2 = Color(nsColor: NSColor(hex: 0x50555F))
private let paperLine = Color(nsColor: NSColor(hex: 0xD5D8DE))
private let orange = Color(nsColor: NSColor(hex: 0xC93C12))

struct PermissionsArt: View {
    let granted: [Bool]
    var body: some View {
        HStack(spacing: 26) {
            tile("hand.tap.fill", "Act", granted[0])
            tile("rectangle.dashed.badge.record", "See", granted[1])
            tile("mic.fill", "Hear", granted[2])
        }
        .environment(\.colorScheme, .light)
    }

    func tile(_ icon: String, _ word: String, _ on: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 30, weight: .semibold)).foregroundStyle(paperInk)
                .frame(width: 78, height: 78)
                .background(RoundedRectangle(cornerRadius: 20).fill(paper))
                .overlay(alignment: .topTrailing) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(on ? Color(nsColor: NSColor(hex: 0x137A50)) : paperInk2)
                        .background(Circle().fill(paper))
                        .offset(x: 7, y: -7)
                }
                .shadow(color: .black.opacity(0.14), radius: 10, y: 5)
            Text(word).font(.system(size: 13, weight: .bold)).foregroundStyle(paperInk)
                .padding(.horizontal, 9).frame(height: 22).background(Capsule().fill(paper.opacity(0.9)))
        }
    }
}

/// The practice directory with the search being done (first try).
struct PracticeStage: View {
    let phase: GuidePhase

    // Stage coordinates (720 x 168): the card's search field and button
    // (header 14 + 17, gap 10, field 28 high).
    static let card = CGRect(x: 150, y: 22, width: 380, height: 126)
    static let field = CGPoint(x: 150 + 16 + 150, y: 22 + 14 + 17 + 10 + 14)
    /// Near the button's right edge, so the caption does not hide its label.
    static let search = CGPoint(x: 150 + 16 + 230 + 8 + 66, y: 22 + 14 + 17 + 10 + 20)
    static let rest = CGPoint(x: 610, y: 116)

    var query: String { phase.rawValue >= GuidePhase.typing.rawValue ? "Jev" : "" }
    var result: String { phase == .done ? "Results for Jev: Jev Lindqvist" : "No search yet" }

    var target: CGPoint {
        switch phase {
        case .idle, .asked: return Self.rest
        case .clickField, .typing: return Self.field
        case .pressSearch, .done: return Self.search
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 5) {
                    ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) {
                        Circle().fill(Color(nsColor: NSColor(hex: $0))).frame(width: 9, height: 9)
                    }
                    Text("Practice: Directory").font(.system(size: 13, weight: .semibold)).foregroundStyle(paperInk).padding(.leading, 8)
                }
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(paperInk2)
                        Text(query.isEmpty ? "Search people" : query).font(.system(size: 13))
                            .foregroundStyle(query.isEmpty ? paperInk2 : paperInk)
                        Spacer()
                    }
                    .padding(.horizontal, 9).frame(width: 230, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(paper))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(phase == .clickField || phase == .typing ? orange : paperLine,
                                                                      lineWidth: phase == .clickField || phase == .typing ? 2 : 1))
                    Text("Search").font(.system(size: 13, weight: .semibold)).foregroundStyle(paperInk)
                        .frame(width: 76, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: NSColor(hex: 0xEEF0F3))))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(phase == .pressSearch ? orange : paperLine,
                                                                          lineWidth: phase == .pressSearch ? 2 : 1))
                }
                HStack(spacing: 6) {
                    if phase == .done {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(nsColor: NSColor(hex: 0x137A50)))
                    }
                    Text(result).font(.system(size: 12, design: .monospaced)).foregroundStyle(paperInk2)
                }
            }
            .padding(.horizontal, 16).padding(.top, 14)
            .frame(width: Self.card.width, height: Self.card.height, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 12).fill(paper))
            .shadow(color: .black.opacity(0.18), radius: 18, y: 10)
            .offset(x: Self.card.minX, y: Self.card.minY)

            if phase == .asked {
                Text("\u{201C}Search the directory for Jev\u{201D}")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(paperInk)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(paper))
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 4)
                    .fixedSize()
                    .offset(x: 470, y: 64)
            }
            if phase.running && phase != .asked {
                Text(phase.caption).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(orange))
                    .fixedSize()
                    .offset(x: target.x + 30, y: target.y + 22)
            }
        }
        .frame(width: 720, height: OnboardingView.practiceHeight)
        .environment(\.colorScheme, .light)
    }
}
