// pulldown-edit: the only tool Claude has in Pulldown.
//
// Claude Code starts this helper and talks to it over standard input and output (MCP, one JSON
// message per line). It knows one action, proposing an edit, and passes every plan to the core of the
// running app. It opens no files and starts no programs.
import Foundation
import PulldownCore

let environment = ProcessInfo.processInfo.environment

func send(_ message: [String: Any]) {
    guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
    data.append(10)
    FileHandle.standardOutput.write(data)
}

func respond(_ id: Any, _ result: [String: Any]) { send(["jsonrpc": "2.0", "id": id, "result": result]) }

func call(_ params: [String: Any]) -> EditTool.Verdict {
    guard params["name"] as? String == EditTool.toolName else { return .init(accepted: false, message: "Unknown tool.") }
    guard let plan = params["arguments"] as? [String: Any], let data = try? JSONSerialization.data(withJSONObject: plan) else {
        return .init(accepted: false, message: "The plan is missing.")
    }
    guard let socket = environment[EditTool.socketKey], let token = environment[EditTool.tokenKey] else {
        return .init(accepted: false, message: "Start this helper from Pulldown.")
    }
    return EditTool.propose(data, socket: socket, token: token)
}

while let line = readLine() {
    guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          let method = message["method"] as? String, let id = message["id"] else { continue }
    let params = message["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        respond(id, ["protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                     "capabilities": ["tools": [String: Any]()], "serverInfo": ["name": EditTool.serverName, "version": "1"]])
    case "ping": respond(id, [:])
    case "tools/list":
        respond(id, ["tools": [["name": EditTool.toolName,
            "description": "Shows the person an edit plan for an open file. Pulldown checks it. Nothing runs until Pulldown or the person starts it. If the plan is refused, the answer says why.",
            "inputSchema": EditPlan.schema]]])
    case "tools/call":
        let verdict = call(params)
        respond(id, ["content": [["type": "text", "text": verdict.message]], "isError": !verdict.accepted])
    default: send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found"]])
    }
}
