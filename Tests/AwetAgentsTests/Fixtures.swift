import Foundation

/// Recorded tool output with all personal data replaced by placeholders, plus broken lines and unknown fields.
enum Fixtures {
    /// 2026-12-22T12:00:00Z
    static let nowEpoch: TimeInterval = 1_797_940_800
    /// 2026-12-22T10:00:00Z
    static let sessionResetEpoch: TimeInterval = 1_797_933_600
    /// 2026-12-29T10:00:00Z
    static let weeklyResetEpoch: TimeInterval = 1_798_538_400
    /// 2026-12-22T09:00:00Z
    static let writtenAtEpoch: TimeInterval = 1_797_930_000
    /// 2026-12-22T09:00:00Z
    static let startedEpoch: TimeInterval = 1_797_930_000

    // MARK: Claude quota

    static func claudeConfig(
        fetchedAtMs: Double,
        precise: Double = 61.6,
        coarse: Double = 62,
        weekly: Double = 25
    ) -> String {
        """
        {
          "cachedUsageUtilization": {
            "fetchedAtMs": \(Int64(fetchedAtMs)),
            "accountUuid": "redacted-placeholder",
            "utilization": {
              "five_hour": {
                "utilization": \(coarse),
                "utilization_precise": \(precise),
                "resets_at": "2026-12-22T10:00:00+00:00",
                "unknown": "ignored"
              },
              "seven_day": {
                "utilization": \(weekly),
                "resets_at": "2026-12-29T10:00:00+00:00"
              }
            }
          },
          "unknownRoot": {"nested": [1, 2, 3]}
        }
        """
    }

    static let claudeStatusLine = """
    {"rate_limits":{"five_hour":{"used_percentage":54,"resets_at":1797933600},"seven_day":{"used_percentage":25,"resets_at":1798538400}},"unknown":{"a":true}}
    """

    static let claudeRateLimitEvent = """
    {"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.54,"resetsAt":1797933600,"status":"allowed"},"seven_day":{"utilization":0.25,"resetsAt":1798538400,"status":"allowed"}},"status":"allowed"},"written_at":"2026-12-22T09:00:00Z","uuid":"redacted-placeholder"}
    """

    // MARK: Claude stream-json

    static let claudeSystemInit = #"{"type":"system","subtype":"init","cwd":"/home/person/project","session_id":"redacted","tools":["Bash","Read"]}"#
    static let claudeMessageStart = #"{"type":"stream_event","event":{"type":"message_start","message":{"id":"msg_01","role":"assistant","content":[]}}}"#
    static let claudeDeltaHalo = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"halo"}}}"#
    static let claudeDeltaWorld = #"{"type":"stream_event","event":{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":" dunia"}}}"#
    static let claudeAssistantFull = #"{"type":"assistant","message":{"id":"msg_01","role":"assistant","content":[{"type":"text","text":"halo dunia"}]}}"#
    static let claudeResultSuccess = #"{"type":"result","subtype":"success","is_error":false,"result":"halo dunia","session_id":"redacted","unknownField":42}"#
    static let claudeResultError = #"{"type":"result","subtype":"error_during_execution","is_error":true,"result":"batas pemakaian habis"}"#
    static let claudePermission = #"{"type":"control_request","request_id":"perm-42","request":{"subtype":"can_use_tool","tool_name":"Bash","input":{"command":"rm -rf build","description":"hapus build"},"permission_suggestions":[],"blocked_path":null}}"#
    static let claudePermissionWrite = #"{"type":"control_request","request_id":"perm-43","request":{"subtype":"can_use_tool","tool_name":"Write","input":{"file_path":"/home/person/project/hello.txt","content":"hi"}}}"#
    static let claudeBrokenLine = #"{"type":"stream_event","event":{"type":"content_block_delta""#
    static let claudeUnknownEvent = #"{"type":"mystery_event","payload":{"anything":true}}"#

    // MARK: Codex app-server

    static let codexInitializeResponse = #"{"id":0,"result":{"userAgent":"codex-cli/0.178.0"}}"#
    static let codexThreadResponse = #"{"id":1,"result":{"thread":{"id":"thread-1","status":"idle"},"model":"sample-model"}}"#
    static let codexTurnStartResponse = #"{"id":2,"result":{"turn":{"id":"turn-1","status":"inProgress"}}}"#
    static let codexDeltaHalo = #"{"method":"item/agentMessage/delta","params":{"delta":"halo","itemId":"item-1","threadId":"thread-1","turnId":"turn-1"}}"#
    static let codexDeltaWorld = #"{"method":"item/agentMessage/delta","params":{"delta":" dunia","itemId":"item-1","threadId":"thread-1","turnId":"turn-1"}}"#
    static let codexTurnCompleted = #"{"method":"turn/completed","params":{"threadId":"thread-1","turn":{"id":"turn-1","status":"completed"}}}"#
    static let codexTurnFailed = #"{"method":"turn/completed","params":{"threadId":"thread-1","turn":{"id":"turn-1","status":"failed","error":{"message":"batas pemakaian habis"}}}}"#
    static let codexErrorRetry = #"{"method":"error","params":{"error":{"message":"jaringan putus"},"willRetry":true,"threadId":"thread-1","turnId":"turn-1"}}"#
    static let codexErrorFatal = #"{"method":"error","params":{"error":{"message":"tidak diizinkan"},"willRetry":false}}"#
    static let codexBrokenLine = #"{"method":"item/agentMessage/delta","params":{"delta":"#
    static let codexUnknownNotification = #"{"method":"future/event","params":{"x":1}}"#

    static let codexRateLimitsResponse = """
    {"id":1,"result":{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1797933600,"extra":"ignored"},"secondary":{"usedPercent":60,"windowDurationMins":10080,"resetsAt":1798538400}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1797933600},"secondary":{"usedPercent":60,"windowDurationMins":10080,"resetsAt":1798538400}}},"planType":"plus","credits":{"hasCredits":false,"unlimited":false},"rateLimitReachedType":null},"unknown":true}
    """

    static let codexRateLimitsNoSecondary = """
    {"id":1,"result":{"rateLimits":{"primary":{"usedPercent":40,"windowDurationMins":300,"resetsAt":1797933600}}}}
    """

    static let codexRateLimitsError = #"{"id":1,"error":{"code":-32603,"message":"akun belum masuk"}}"#

    static let codexCommandApproval = #"{"id":7,"method":"item/commandExecution/requestApproval","params":{"threadId":"thread-1","turnId":"turn-1","itemId":"item-1","command":"rm -rf build","cwd":"/home/person/project","reason":"hapus build","startedAtMs":1797930000000,"approvalId":null}}"#
    static let codexFileChangeApproval = #"{"id":8,"method":"item/fileChange/requestApproval","params":{"threadId":"thread-1","turnId":"turn-1","itemId":"item-2","grantRoot":"/home/person/project","reason":"ubah berkas","startedAtMs":1797930001000}}"#
    static let codexPermissionsApproval = #"{"id":9,"method":"item/permissions/requestApproval","params":{"threadId":"thread-1","turnId":"turn-1","itemId":"item-3","permissions":{"fileSystem":{"write":["/home/person/project"]},"network":{"enabled":false}},"reason":"tulis berkas","cwd":"/home/person/project","startedAtMs":1797930002000}}"#
    static let codexUnknownRequest = #"{"id":10,"method":"item/tool/call","params":{"threadId":"thread-1","callId":"c1","tool":"x","arguments":{}}}"#
    static let codexLegacyExecApproval = #"{"id":11,"method":"execCommandApproval","params":{"conversationId":"c","callId":"call-1","command":["ls","-la"],"cwd":"/home/person/project","reason":"lihat isi"}}"#
    static let codexLegacyPatchApproval = #"{"id":12,"method":"applyPatchApproval","params":{"conversationId":"c","callId":"call-2","fileChanges":{"a.txt":{"type":"update"}},"reason":"ubah a.txt"}}"#

    // MARK: Sessions

    static func claudeSession(pid: Int, id: String, cwd: String = "/home/person/project", startedAtMs: Double, status: String) -> String {
        """
        {"pid":\(pid),"sessionId":"\(id)","cwd":"\(cwd)","startedAt":\(Int(startedAtMs)),"procStart":"Mon Dec 22 09:00:00 2026","version":"2.1.355","kind":"interactive","status":"\(status)","statusUpdatedAt":\(Int(startedAtMs)),"name":"work","unknownField":{"a":1}}
        """
    }

    static func codexRollout(
        id: String,
        cwd: String = "/home/person/project",
        startedISO: String = "2026-12-22T09:00:00.000Z",
        completed: Bool,
        extraLines: [String] = []
    ) -> String {
        var lines = [
            #"{"timestamp":"\#(startedISO)","type":"session_meta","payload":{"id":"\#(id)","timestamp":"\#(startedISO)","cwd":"\#(cwd)","cli_version":"0.178.0","originator":"codex_cli_rs","source":"cli","unknown":"x"}}"#,
            #"{"timestamp":"\#(startedISO)","type":"event_msg","payload":{"type":"task_started","turn_id":"t1"}}"#,
            #"{"type":"turn_context","payload":{"cwd":"\#(cwd)","unknown":true}}"#,
            #"{"timestamp":"\#(startedISO)","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":40,"window_minutes":300,"resets_at":1797933600}}}}"#,
        ]
        lines.append(contentsOf: extraLines)
        if completed {
            lines.append(#"{"timestamp":"\#(startedISO)","type":"event_msg","payload":{"type":"task_complete","last_agent_message":"ok"}}"#)
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
