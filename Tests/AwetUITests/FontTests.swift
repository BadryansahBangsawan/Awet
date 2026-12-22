import AwetUI
import CoreText
import Testing

/// A new font object per redraw makes the memory of an open window grow without end.
@Test func theSameFontIsMadeOnce() {
    #expect(AwetFont.ctFont(size: 17, weight: .semibold) === AwetFont.ctFont(size: 17, weight: .semibold))
    #expect(AwetFont.ctFont(size: 17, weight: .semibold) !== AwetFont.ctFont(size: 17, weight: .bold))
    #expect(CTFontGetSize(AwetFont.ctFont(size: 41, weight: .medium)) == 41)
}
