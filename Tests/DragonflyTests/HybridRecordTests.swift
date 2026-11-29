import Foundation
import Testing
@testable import Dragonfly

@Suite struct HybridRecordTests {
    private func line(_ id: String, _ speaker: String = "them", via: String? = nil) -> TranscriptLine {
        TranscriptLine(id: id, t: 0, speaker: speaker, src: "x", srcLang: "en", dstLang: "zh", via: via)
    }

    @Test func onlyAMeetingThatHeardBothShowsPlaces() {
        #expect(!RecordList.heardBoth([line("a"), line("b")]))
        #expect(!RecordList.heardBoth([line("a", via: "room"), line("b", via: "room")]))
        // Your own lines (the talk key) don't make it a meeting that heard the Mac.
        #expect(!RecordList.heardBoth([line("a", via: "room"), line("b", "me")]))
        #expect(RecordList.heardBoth([line("a", via: "room"), line("b")]))
    }

    @Test func aChangeOfPlaceStartsANewRun() {
        let ls = [line("a"), line("b"), line("c", via: "room"), line("d", "me"), line("e", via: "room"), line("f")]
        #expect(RecordList.placeStarts(ls) == ["a", "c", "e", "f"])
    }

    @Test func anUnpluggedMicSaysWhatTookOver() {
        #expect(RoomMicLoss.detail(next: "MacBook Pro Microphone", builtIn: true, both: true) == L("Now using the Mac's microphone"))
        #expect(RoomMicLoss.detail(next: "Jabra Speak 510", builtIn: false, both: false) == L("Now using Jabra Speak 510"))
        #expect(RoomMicLoss.detail(next: nil, builtIn: false, both: true) == L("Hearing the Mac only"))
        #expect(RoomMicLoss.detail(next: nil, builtIn: false, both: false) == L("No other microphone, so listening is paused"))
    }
}
