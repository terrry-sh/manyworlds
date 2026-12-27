"""Local ACP peer for the server tests and manual GUI smoke checks."""

import json
import os
import sys


def receive():
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    packet = json.loads(line)
    assert packet["jsonrpc"] == "2.0" and "v" not in packet
    return packet


def send(**packet):
    print(json.dumps({"jsonrpc": "2.0", **packet}), flush=True)


def update(event, **fields):
    send(method="session/update", params={
        "sessionId": "project",
        "update": {"sessionUpdate": event, **fields},
    })


def say(text):
    update("agent_message_chunk", content={"type": "text", "text": text})


assert not sys.stdin.isatty() and not sys.stdout.isatty()
assert "MW_AGENT_FD" not in os.environ
init = receive()
assert init["method"] == "initialize" and init["params"]["protocolVersion"] == 1
assert not init["params"]["clientCapabilities"].get("terminal")
send(id=init["id"], result={"protocolVersion": 1, "agentCapabilities": {}})
new = receive()
assert new["method"] == "session/new" and new["params"]["mcpServers"] == []
assert os.path.samefile(new["params"]["cwd"], os.getcwd())
settings = [
    {"id": "model", "type": "select", "name": "Model", "currentValue": "fast",
     "options": [{"group": "local", "name": "Local", "options": [
         {"name": "Fast", "value": "fast"}, {"name": "Thorough", "value": "thorough"}]}]},
    {"id": "mode", "type": "select", "name": "Mode", "currentValue": "ask",
     "options": [{"name": "Ask", "value": "ask"}, {"name": "Plan", "value": "plan"}]},
]
send(id=new["id"], result={"sessionId": "project", "configOptions": settings})

while True:
    prompt = receive()
    if prompt["method"] == "session/set_config_option":
        params = prompt["params"]
        assert params["sessionId"] == "project"
        option = next(o for o in settings if o["id"] == params["configId"])
        option["currentValue"] = params["value"]
        send(id=prompt["id"], result={"configOptions": settings})
        continue
    assert prompt["method"] == "session/prompt"
    assert prompt["params"]["sessionId"] == "project"
    block, *links = prompt["params"]["prompt"]
    assert block["type"] == "text"
    if links:
        assert all(link["type"] == "resource_link" for link in links)
        say(json.dumps(links))
        send(id=prompt["id"], result={"stopReason": "end_turn"})
        continue
    if block["text"] == "error":
        send(id=prompt["id"], error={"code": -32603, "message": "Try again"})
        continue
    edit = block["text"].startswith("Add a greeting")
    if edit:
        steps = [{"content": "Choose a greeting", "status": "completed", "priority": "medium"},
                 {"content": "Update hello.py", "status": "in_progress", "priority": "high"}]
        update("plan", entries=steps)
        say("### Welcome message\nI’ll use a **named greeting** with a `name` argument.\n\n```py")
        say('thon\ndef greet(name):\n    return f"Hello, {name}!"\n```\n')
        tool = {"toolCallId": str(prompt["id"]), "title": "Update greeting", "status": "pending",
                "kind": "edit", "rawInput": {"file": "hello.py"}}
    else:
        say("I’ll check ")
        say("the project files.")
        tool = {"toolCallId": str(prompt["id"]), "title": "Read README.md", "status": "pending"}
    update("tool_call", **tool)
    if edit:
        tool = {"toolCallId": tool["toolCallId"], "title": "Update greeting",
                "content": [{"type": "diff", "path": "hello.py",
                             "oldText": 'def greet(name):\n    return "Hello!"\n',
                             "newText": 'def greet(name):\n    return f"Hello, {name}!"\n'}]}
    send(id="read", method="session/request_permission", params={
        "sessionId": "project", "toolCall": tool,
        "options": [
            {"optionId": "yes", "name": "Allow once", "kind": "allow_once"},
            {"optionId": "no", "name": "Reject", "kind": "reject_once"},
        ],
    })
    reply = receive()
    if reply.get("method") == "session/cancel":
        assert "id" not in reply and reply["params"]["sessionId"] == "project"
        assert receive()["result"]["outcome"] == {"outcome": "cancelled"}
        send(id=prompt["id"], result={"stopReason": "cancelled"})
        continue
    assert reply["id"] == "read"
    outcome = reply["result"]["outcome"]
    assert outcome["outcome"] == "selected" and outcome["optionId"] in ("yes", "no")
    allowed = outcome["optionId"] == "yes"
    if edit:
        update("tool_call_update", toolCallId=tool["toolCallId"],
               rawOutput="Simulated edit approved." if allowed else "Edit declined.")
        steps[1]["status"] = "completed" if allowed else "pending"
        update("plan", entries=steps)
    update("tool_call_update", toolCallId=tool["toolCallId"], status="completed" if allowed else "failed")
    say("Permission granted." if allowed else "Permission declined.")
    send(id=prompt["id"], result={"stopReason": "end_turn"})
