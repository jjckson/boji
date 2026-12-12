import Foundation

/// 保存时保留手机不认识的字段。
///
/// 服务端以后新增的可选字段（例如 profile.nutritionTargets），旧版手机的结构体里没有。
/// 如果直接把结构体整体编码上传，用户在手机上一保存就会把这些字段抹掉。
///
/// 做法：把原记录解码成手机的结构体再编码回去（roundTrip），roundTrip 里有的键就是手机认识的。
/// - 手机认识的键：以本次编辑为准；编辑里没有了，说明用户清空了，保持清空。
/// - 手机不认识的键：从原记录原样保留。
/// - 数组按元素的 `id` 匹配后递归处理；没有 `id` 的数组以本次编辑为准。
extension JSONValue {
    static func preservingUnknownFields(edited: JSONValue, original: JSONValue, roundTrip: JSONValue) -> JSONValue {
        switch (edited, original, roundTrip) {
        case (.object(let edits), .object(let originals), .object(let modeled)):
            var merged = edits
            for (key, originalValue) in originals {
                if let editedValue = edits[key] {
                    if let modeledValue = modeled[key] {
                        merged[key] = preservingUnknownFields(edited: editedValue, original: originalValue, roundTrip: modeledValue)
                    }
                } else if modeled[key] == nil {
                    merged[key] = originalValue
                }
            }
            return .object(merged)
        case (.array(let edits), .array(let originals), .array(let modeled)) where originals.count == modeled.count:
            var pairs: [String: (JSONValue, JSONValue)] = [:]
            for (originalValue, modeledValue) in zip(originals, modeled) {
                if let id = originalValue.elementID { pairs[id] = (originalValue, modeledValue) }
            }
            guard !pairs.isEmpty else { return edited }
            return .array(edits.map { element in
                guard let id = element.elementID, let pair = pairs[id] else { return element }
                return preservingUnknownFields(edited: element, original: pair.0, roundTrip: pair.1)
            })
        default:
            return edited
        }
    }
    fileprivate var elementID: String? {
        if case .object(let fields) = self, case .string(let id)? = fields["id"] { return id }
        return nil
    }
}

extension AppStore {
    /// 把本次编辑编码成 JSON，并保留原记录里手机不认识的字段。原记录无法解码成当前结构体时，直接使用本次编辑。
    func encodePreservingUnknownFields<T: RecordPayload>(_ payload: T, existing: LocalRecord?) throws -> JSONValue {
        let edited = try JSONValue.value(payload)
        guard let existing, existing.kind == T.kind,
              let original = try? JSONDecoder().decode(JSONValue.self, from: existing.payload),
              let decoded = try? JSONDecoder().decode(T.self, from: existing.payload),
              let roundTrip = try? JSONValue.value(decoded) else { return edited }
        return JSONValue.preservingUnknownFields(edited: edited, original: original, roundTrip: roundTrip)
    }
}
