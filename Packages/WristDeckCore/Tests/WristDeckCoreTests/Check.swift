import Testing
/// `#expect` cannot wrap mutating calls, which most of these value types need.
func check(_ ok: Bool, _ note: Comment? = nil, at l: SourceLocation = #_sourceLocation) { #expect(ok, note, sourceLocation: l) }
