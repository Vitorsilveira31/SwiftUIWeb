import Testing
@testable import SwiftUIWeb
@_spi(Renderer) @testable import SwiftUIWebCore
@_spi(Renderer) @testable import SwiftUIWebFeatures
@_spi(Renderer) @testable import SwiftUIWebFiber

/// An application's environment key that holds a plain value (numbers, a struct of numbers) keeps its stamp when a parent
/// that renders again sets the same value, as SwiftUI compares such values bit by bit: a view that read it and whose inputs
/// did not change is not rendered again. A changed value renders it again, and a value that is not plain is stamped per
/// write, as before.
@Suite(.serialized)
@MainActor
struct EnvironmentPlainValueReuseTests {
  /// A plain value that is not `Hashable`, so the write goes through the subscript an application's key uses.
  struct Size { var width: Double; var height: Double }
  /// Not plain: it holds a string.
  struct Caption { var text: String }

  enum SizeKey: EnvironmentKey { static let defaultValue = Size(width: 0, height: 0) }
  enum CaptionKey: EnvironmentKey { static let defaultValue = Caption(text: "") }
  struct Offset { var value: Double }
  enum OffsetKey: EnvironmentKey { static let defaultValue = Offset(value: 0) }
  struct Flag { var on: Bool }
  enum FlagKey: EnvironmentKey { static let defaultValue = Flag(on: true) }

  final class Log { var bodies = 0 }

  private struct SizeRow: View {
    let title: String
    let log: Log
    @Environment(\.testPlainSize) private var size
    var body: some View {
      log.bodies += 1
      return Text("\(title) \(Int(size.height))")
    }
    static var _comparesInputs: Bool { true }
    static func _sameInputs(_ lhs: SizeRow, _ rhs: SizeRow) -> Bool {
      _swiftUIWebSame(lhs.title, rhs.title) && _swiftUIWebSame(lhs.log, rhs.log)
    }
  }

  private struct CaptionRow: View {
    let title: String
    let log: Log
    @Environment(\.testCaption) private var caption
    var body: some View {
      log.bodies += 1
      return Text("\(title) \(caption.text)")
    }
    static var _comparesInputs: Bool { true }
    static func _sameInputs(_ lhs: CaptionRow, _ rhs: CaptionRow) -> Bool {
      _swiftUIWebSame(lhs.title, rhs.title) && _swiftUIWebSame(lhs.log, rhs.log)
    }
  }

  private struct SizePage: View {
    @State var tick = 0
    @State var height = 100.0
    let log: Log
    var body: some View {
      VStack {
        // A branch on the state makes the page render again (a text alone would be updated in place).
        if tick % 2 == 0 { Text("even \(tick)") } else { Text("odd \(tick)") }
        ForEach(["a", "b", "c"], id: \.self) { SizeRow(title: $0, log: log) }
      }
      .environment(\.testPlainSize, Size(width: 320, height: height))
    }
  }

  private struct CaptionPage: View {
    @State var tick = 0
    let log: Log
    var body: some View {
      VStack {
        if tick % 2 == 0 { Text("even \(tick)") } else { Text("odd \(tick)") }
        ForEach(["a", "b", "c"], id: \.self) { CaptionRow(title: $0, log: log) }
      }
      .environment(\.testCaption, Caption(text: "same"))
    }
  }

  private func pass(_ tree: FiberTree) { _ = tree.renderNode }

  private func setUpReuse() -> () -> Void {
    _ViewReuse.enabled = true
    return { _ViewReuse.enabled = false }
  }

  @Test
  func aPlainValueSetAgainUnchangedKeepsItsStamp() {
    let id = _storedTypeID(SizeKey.self)
    var first = EnvironmentValues()
    first[SizeKey.self] = Size(width: 1, height: 2)
    var again = first
    again[SizeKey.self] = Size(width: 1, height: 2)
    #expect(again._stamp(for: id) == first._stamp(for: id))
    var other = first
    other[SizeKey.self] = Size(width: 1, height: 3)
    #expect(other._stamp(for: id) != first._stamp(for: id))
  }

  /// The stamp is the value's bytes: many other plain values written in between (more than any table of numbers keeps)
  /// do not change it.
  @Test
  func anUnchangedPlainValueKeepsItsStampAfterManyOtherValues() {
    let id = _storedTypeID(SizeKey.self)
    var first = EnvironmentValues()
    first[SizeKey.self] = Size(width: 1, height: 2)
    var other = EnvironmentValues()
    for index in 0..<5_000 { other[OffsetKey.self] = Offset(value: Double(index)) }
    var again = EnvironmentValues()
    again[SizeKey.self] = Size(width: 1, height: 2)
    #expect(again._stamp(for: id) == first._stamp(for: id))
  }

  /// A plain value whose bytes are zeros (`false`) is a value, not the absence of one: a view that read the default is
  /// rendered again once the value is set.
  @Test
  func aPlainValueOfZerosIsNotTheAbsentValue() {
    let id = _storedTypeID(FlagKey.self)
    var set = EnvironmentValues()
    set[FlagKey.self] = Flag(on: false)
    #expect(set._stamp(for: id) != EnvironmentValues()._stamp(for: id))
  }

  @Test
  func aValueThatIsNotPlainIsStampedPerWrite() {
    let id = _storedTypeID(CaptionKey.self)
    var first = EnvironmentValues()
    first[CaptionKey.self] = Caption(text: "a")
    var again = first
    again[CaptionKey.self] = Caption(text: "a")
    #expect(again._stamp(for: id) != first._stamp(for: id))
  }

  /// The parent renders again and sets the same plain value: the rows that read it are not rendered again.
  @Test
  func aRowReadingAnUnchangedPlainValueIsNotRenderedAgainWithItsParent() {
    let restore = setUpReuse()
    defer { restore() }
    let log = Log()
    let page = SizePage(log: log)
    let tree = FiberTree(VStack { page })
    tree.setExternalInvalidationHandler({}, deferUpdates: true)
    #expect(log.bodies == 3)
    page.tick = 1
    pass(tree)
    #expect(tree.root.renderNode.htmlDescription.contains("odd 1"))
    #expect(log.bodies == 3, "the rows' bodies ran \(log.bodies) times")
  }

  /// The parent sets another value: every row that read it renders again and shows it.
  @Test
  func aRowRendersAgainWhenThePlainValueItReadChanges() {
    let restore = setUpReuse()
    defer { restore() }
    let log = Log()
    let page = SizePage(log: log)
    let tree = FiberTree(VStack { page })
    tree.setExternalInvalidationHandler({}, deferUpdates: true)
    #expect(log.bodies == 3)
    page.height = 240
    pass(tree)
    #expect(tree.root.renderNode.htmlDescription.contains("a 240"))
    #expect(log.bodies == 6, "the rows' bodies ran \(log.bodies) times")
  }

  /// A value that is not plain keeps the stamp per write: the rows render again with their parent, as before.
  @Test
  func aRowReadingAValueThatIsNotPlainRendersAgainWithItsParent() {
    let restore = setUpReuse()
    defer { restore() }
    let log = Log()
    let page = CaptionPage(log: log)
    let tree = FiberTree(VStack { page })
    tree.setExternalInvalidationHandler({}, deferUpdates: true)
    #expect(log.bodies == 3)
    page.tick = 1
    pass(tree)
    #expect(tree.root.renderNode.htmlDescription.contains("odd 1"))
    #expect(log.bodies == 6, "the rows' bodies ran \(log.bodies) times")
  }
}

extension EnvironmentValues {
  var testPlainSize: EnvironmentPlainValueReuseTests.Size {
    get { self[EnvironmentPlainValueReuseTests.SizeKey.self] }
    set { self[EnvironmentPlainValueReuseTests.SizeKey.self] = newValue }
  }
  var testCaption: EnvironmentPlainValueReuseTests.Caption {
    get { self[EnvironmentPlainValueReuseTests.CaptionKey.self] }
    set { self[EnvironmentPlainValueReuseTests.CaptionKey.self] = newValue }
  }
}
