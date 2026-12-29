import Foundation

func fakeLogin(_ name: String, rotation: Int = 1, multiple: Bool = false) throws -> Data {
    let fields: [String:Any] = [
        "email":"\(name)@example.invalid",
        "https://api.openai.com/auth":["chatgpt_user_id":"user-\(name)","chatgpt_account_id":"room-\(name)","chatgpt_plan_type":"pro"]
    ]
    let encoded = try JSONSerialization.data(withJSONObject:fields).base64EncodedString()
        .replacingOccurrences(of:"=",with:"").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"+",with:"-")
    let jwt = "fixture.\(encoded).\(rotation)"
    var document: [String:Any] = ["auth_mode":"chatgpt",
        "tokens":["id_token":jwt,"access_token":jwt,"refresh_token":"rotation-\(rotation)","account_id":"room-\(name)"]]
    if multiple { document["other_sessions"] = [["synthetic":true]] }
    return try JSONSerialization.data(withJSONObject:document)
}
