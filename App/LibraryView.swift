import AppKit
import SwiftUI

struct LocalPreview: View {
  let url: URL
  var edge: Int = 1720
  @Stored var bitmap: CGImage?
  @Stored var failed = false
  @Stored var zoom = false
  @Stored var offset = CGSize.zero
  @Stored var anchor = CGSize.zero
  var body: some View {
    GeometryReader { geo in
      ZStack {
        Color.black.opacity(0.14)
        if let bitmap {
          Image(decorative: bitmap, scale: 1).resizable().scaledToFit().scaleEffect(zoom ? 2.5 : 1)
            .offset(offset)
        } else if failed {
          Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Color.ash)
        } else if edge > 200 {
          ProgressView().controlSize(.small)
        }
      }.frame(width: geo.size.width, height: geo.size.height).clipped().contentShape(Rectangle())
        .onTapGesture(count: 2) {
          if edge > 200 {
            zoom.toggle()
            offset = .zero
            anchor = .zero
          }
        }
        .gesture(
          DragGesture().onChanged { v in
            guard zoom else { return }
            offset.width = min(
              geo.size.width * 0.75, max(-geo.size.width * 0.75, anchor.width + v.translation.width)
            )
            offset.height = min(
              geo.size.height * 0.75,
              max(-geo.size.height * 0.75, anchor.height + v.translation.height))
          }.onEnded { _ in anchor = offset }, including: zoom ? .all : .subviews)
    }.task(id: url) {
      bitmap = nil
      failed = false
      zoom = false
      offset = .zero
      anchor = .zero
      let source = url
      let limit = edge
      let value = await Task.detached(priority: .userInitiated) {
        guard LibrarySnapshot.signature(source) != nil else { return nil as CGImage? }
        return try? Picture(url: source, limit: limit).image
      }.value
      if !Task.isCancelled {
        bitmap = value
        failed = value == nil
      }
    }
  }
}
struct CategoryShortcut: NSViewRepresentable {
  var select: () -> Void
  final class ShortcutView: NSView {
    var select: () -> Void = {}
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
      guard let window, event.window === window, window.attachedSheet == nil,
        !(window.firstResponder is NSText), event.type == .keyDown,
        event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command,
        event.charactersIgnoringModifiers?.lowercased() == "a"
      else { return super.performKeyEquivalent(with: event) }
      if !event.isARepeat { select() }
      return true
    }
  }
  func makeNSView(context: Context) -> ShortcutView { ShortcutView() }
  func updateNSView(_ nsView: ShortcutView, context: Context) { nsView.select = select }
}
