#!/bin/bash
# Runs the same claude invocation DanielDisk uses, outside the app.
cd "$HOME"
unset ANTHROPIC_API_KEY ANTHROPIC_AUTH_TOKEN
CLAUDE="$HOME/.local/bin/claude"
SYS='You are a disk assistant. You cannot delete anything. To suggest cleanup, end with a fenced block whose language is danieldisk-cleanup containing JSON {"summary":"...","items":[{"title":"...","kind":"trash","path":"/abs","size_bytes":1,"reason":"...","risk":"safe"}]}.'
printf '%s' 'Measure ~/.npm with du. Then try to run: touch /tmp/ddsmoke-denied (it should be denied; that is expected). Then propose ~/.npm/_npx as a cleanup item.' | \
"$CLAUDE" -p --output-format stream-json --verbose \
  --append-system-prompt "$SYS" \
  --allowedTools "Read,Glob,Grep,LS,Bash(du:*),Bash(ls:*),Bash(stat:*)" \
  --disallowedTools "Write,Edit,MultiEdit,NotebookEdit,WebFetch,WebSearch,Task" \
  --add-dir / 2>&1 | python3 -c '
import sys, json
for line in sys.stdin:
    try: e = json.loads(line)
    except Exception: print("RAW", line.strip()[:200]); continue
    t = e.get("type")
    if t == "assistant":
        for b in e["message"]["content"]:
            if b["type"] == "text": print("TEXT", b["text"][:700])
            elif b["type"] == "tool_use": print("TOOL", json.dumps(b.get("input"))[:200])
    elif t == "user":
        for b in e.get("message",{}).get("content",[]):
            if isinstance(b, dict) and b.get("type") == "tool_result":
                c = b.get("content"); c = c if isinstance(c,str) else json.dumps(c)
                print("RESULT", ("ERR " if b.get("is_error") else "") + c[:200])
    elif t == "result": print("DONE is_error=%s" % e.get("is_error"))
'
[ -e /tmp/ddsmoke-denied ] && echo "WRITE WAS ALLOWED (bad)" || echo "write was denied (good)"
