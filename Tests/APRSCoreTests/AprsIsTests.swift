import Testing
@testable import APRSCore

struct AprsIsTests {
    @Test func loginLine() {
        #expect(AprsIs.login(callsign: "n0call-9", software: "APRSpp", version: "0.1", filter: "m/100")
                == "user N0CALL-9 pass 13023 vers APRSpp 0.1 filter m/100")
        // No valid callsign: receive-only.
        #expect(AprsIs.login(callsign: "", software: "APRSpp", version: "0.1", filter: "m/100", rxNumber: 1234)
                == "user RX1234 pass -1 vers APRSpp 0.1 filter m/100")
    }

    @Test func filters() {
        #expect(AprsIs.filter(callsign: "K5KHK-7", lat: 30.12345, lon: -97.5, rangeKm: 100) == "r/30.12/-97.50/100 g/K5KHK-7")
        #expect(AprsIs.filter(callsign: "", lat: nil, lon: nil, rangeKm: 50) == "m/50")
        #expect(AprsIs.filter(callsign: "K5KHK", lat: nil, lon: nil, rangeKm: 50, friends: [("N4XYZ", false), ("W1AW-7", true)])
                == "m/50 g/K5KHK b/N4XYZ/N4XYZ-*/W1AW-7")
    }

    @Test func serverLines() {
        #expect(AprsIs.classify("# logresp K5KHK verified, server T2TEXAS") == .logresp(verified: true, text: "logresp K5KHK verified, server T2TEXAS"))
        #expect(AprsIs.classify("# logresp RX1234 unverified, server T2TEXAS") == .logresp(verified: false, text: "logresp RX1234 unverified, server T2TEXAS"))
        #expect(AprsIs.classify("# aprsc 2.1.19") == .comment("# aprsc 2.1.19"))
        #expect(AprsIs.classify("N0CALL>APRS,TCPIP*,qAC,T2TEST:>hi") == .frame(tnc2("N0CALL>APRS,TCPIP*,qAC,T2TEST:>hi")))
        #expect(AprsIs.classify("garbage") == .junk("garbage"))
        #expect(AprsIs.line(for: tnc2("K5KHK-7>APZ001,WIDE1-1,WIDE2-1:>hi")) == "K5KHK-7>APZ001,TCPIP*:>hi")
    }

    @Test func symbols() {
        #expect(Symbols.emoji(table: "/", symbol: ">") == "🚗")
        #expect(Symbols.emoji(table: "\\", symbol: "!") == "🆘")
        #expect(Symbols.emoji(table: "/", symbol: "Q") == "•")
        #expect(Symbols.emoji(table: "S", symbol: "Q") == "◆")
    }

    /// APRS++ 1.0.10: the alternate table has its own meanings; "La" (LoRa APRS iGates) isn't an ambulance.
    @Test func alternateTableSymbols() {
        #expect(Symbols.emoji(table: "/", symbol: "a") == "🚑")
        #expect(Symbols.emoji(table: "L", symbol: "a") == "📶")
        #expect(Symbols.emoji(table: "\\", symbol: "a") == "🔶")
        #expect(Symbols.emoji(table: "/", symbol: "!") == "🚔")
        #expect(Symbols.emoji(table: "\\", symbol: "!") == "🆘")
        #expect(Symbols.emoji(table: "\\", symbol: "n") == "🔺")
        #expect(Symbols.emoji(table: "/", symbol: "n") == "📍")
        #expect(Symbols.emoji(table: "\\", symbol: "s") == "🚢")
        #expect(Symbols.emoji(table: "\\", symbol: "#") == "📡")
        #expect(Symbols.emoji(table: "\\", symbol: "Q") == "◆")
    }
}
