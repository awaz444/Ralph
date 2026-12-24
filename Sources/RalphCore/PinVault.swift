import Foundation
import CommonCrypto
import Security

public struct PinVerifier: Codable {
    public let salt: Data
    public let digest: Data
    public let rounds: UInt32
    public init(pin: String) throws {
        guard pin.count == PinEntry.length, Self.valid(pin) else { throw AppError.message("Use 4 digits for your PIN.") }
        var bytes = [UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes) == errSecSuccess else { throw AppError.message("Could not create a secure PIN salt.") }
        salt = Data(bytes); rounds = 210_000; digest = try Self.derive(pin,salt:salt,rounds:rounds)
    }
    /// Checking still accepts 4–8 digits, so a PIN set before four boxes keeps working.
    public static func valid(_ pin: String) -> Bool { pin.range(of:"^[0-9]{4,8}$",options:.regularExpression) != nil }
    public func matches(_ pin: String) -> Bool {
        guard Self.valid(pin), let candidate = try? Self.derive(pin,salt:salt,rounds:rounds), candidate.count == digest.count else { return false }
        return zip(candidate,digest).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
    private static func derive(_ pin: String,salt: Data,rounds: UInt32) throws -> Data {
        guard (100_000...1_000_000).contains(rounds), salt.count == 32 else { throw AppError.message("Invalid PIN configuration.") }
        var output = [UInt8](repeating:0,count:32)
        let status = pin.withCString { password in salt.withUnsafeBytes { saltBytes in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),password,pin.utf8.count,saltBytes.bindMemory(to:UInt8.self).baseAddress,salt.count,CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),rounds,&output,output.count)
        } }
        guard status == kCCSuccess else { throw AppError.message("PIN verification failed.") }; return Data(output)
    }
}

public struct PinVault {
    public let root: URL
    public init(root: URL) { self.root = root }
    public var configured: Bool { FileManager.default.fileExists(atPath:root.appendingPathComponent("pin-verifier.json").path) }
    private struct Attempts: Codable { var failures = 0; var until: Date? }
    private var attemptsURL: URL { root.appendingPathComponent("pin-attempts.json") }
    public func set(_ pin: String) throws {
        let record = try PinVerifier(pin:pin)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let url = root.appendingPathComponent("pin-verifier.json")
        try JSONEncoder().encode(record).write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        try JSONEncoder().encode(Attempts()).write(to:attemptsURL,options:.atomic)
    }
    public func verify(_ pin: String,now: Date = Date()) throws -> Bool {
        var attempts = (try? JSONDecoder().decode(Attempts.self,from:Data(contentsOf:attemptsURL))) ?? Attempts()
        if let until = attempts.until, until > now { throw AppError.message("Try again in \(Int(ceil(until.timeIntervalSince(now)))) seconds.") }
        let verifier = try JSONDecoder().decode(PinVerifier.self,from:Data(contentsOf:root.appendingPathComponent("pin-verifier.json")))
        let valid = verifier.matches(pin)
        if valid { attempts = Attempts() }
        else { attempts.failures += 1; if attempts.failures >= 5 { attempts.until = now.addingTimeInterval(30); attempts.failures = 0 } }
        try JSONEncoder().encode(attempts).write(to:attemptsURL,options:.atomic)
        return valid
    }
}

public enum WorkStreak {
    public static func count(_ dates: [String],now: Date = Date(),timeZone: String = TimeZone.current.identifier) -> Int {
        var calendar = Calendar(identifier:.gregorian); calendar.timeZone = TimeZone(identifier:timeZone) ?? .current
        let values = Set(dates)
        var day = calendar.startOfDay(for:now)
        if !values.contains(Dates.dayString(day,timeZone:timeZone)) { day = calendar.date(byAdding:.day,value:-1,to:day)! }
        var count = 0
        while values.contains(Dates.dayString(day,timeZone:timeZone)) { count += 1; day = calendar.date(byAdding:.day,value:-1,to:day)! }
        return count
    }
}
