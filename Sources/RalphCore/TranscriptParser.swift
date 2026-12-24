import Foundation

public enum TranscriptParser {
    public static func segments(_ data: Data) throws -> [TranscriptSegment] {
        guard let object = try JSONSerialization.jsonObject(with:data) as? [String:Any], let rows = object["transcription"] as? [[String:Any]] else { throw AppError.message("No timestamped transcript in this response.") }
        return try rows.enumerated().map { index,row in
            guard let offsets = row["offsets"] as? [String:Any], let start = offsets["from"] as? Double, start >= 0, let text = row["text"] as? String else { throw AppError.message("Invalid transcript timestamp.") }
            let end = (offsets["to"] as? Double).map { $0/1000 }
            return TranscriptSegment(id:index,start:start/1000,text:text.trimmingCharacters(in:.whitespacesAndNewlines),end:end)
        }
    }
}
