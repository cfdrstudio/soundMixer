import Foundation

/// DDC/CI message framing (VESA MCCS), as sent over IOAVService on Apple silicon.
public enum DDC {
    public static let volumeCode: UInt8 = 0x62
    public static let muteCode: UInt8 = 0x8D

    static func packet(_ payload: [UInt8], seed: UInt8) -> [UInt8] {
        let body = [UInt8(0x80 | (payload.count + 1)), UInt8(payload.count)] + payload
        return body + [body.reduce(seed, ^)]
    }

    public static func setPacket(code: UInt8, value: UInt16) -> [UInt8] {
        packet([code, UInt8(value >> 8), UInt8(value & 0xFF)], seed: 0x6E ^ 0x51)
    }

    public static func getPacket(code: UInt8) -> [UInt8] {
        packet([code], seed: 0x6E)
    }

    /// Parses the 11-byte "VCP feature reply".
    public static func parseReply(_ r: [UInt8], code: UInt8) -> (current: UInt16, maximum: UInt16)? {
        guard r.count >= 11,
              r[0..<10].reduce(UInt8(0x50), ^) == r[10],
              r[2] == 0x02, r[3] == 0, r[4] == code else { return nil }
        let maximum = UInt16(r[6]) << 8 | UInt16(r[7])
        let current = UInt16(r[8]) << 8 | UInt16(r[9])
        return maximum > 0 ? (current, maximum) : nil
    }
}
