-- Run only the bundled reader, outside of any visible tab. An unattached
-- block does not change window focus. It expires even if the client disconnects.
local sessions = assert(rex.call("session.list")).sessions or {}
local sid = sessions[1] and sessions[1].session_id
local temporary = not sid
if temporary then sid = assert(rex.call("session.create",{})).session_id end
local block
local ok, payload = pcall(function()
    assert(rex.call("session.attach",{session_id=sid}))
    local script = [[
        for root in "$HOME/Applications" /Applications; do
            py="$root/Rex Projects.app/Contents/Resources/Runtime/bin/python3"
            if [ -x "$py" ]; then exec "$py" -I -B -c "$1" "$2"; fi
        done
        exit 1
    ]]
    block = assert(rex.call("session.new_block",{
        session_id=sid,flavor="com.superlogical.terminal.shell",
        options={shell="none",command={"/bin/sh","-c",script,"rex-history",rex.args.reader,rex.args.mode or "all"},
                 exit={on_completion=true,quick_exit_threshold_ms=0}}
    })).block_id
    for i=1,30 do
        rex.sleep(0.2)
        local t = rex.call("com.superlogical.terminal.format",{
            session_id=sid,block_id=block,args={trim=true,unwrap=true}
        })
        if not t then break end
        local encoded = t.content:match("RXH1:([A-Za-z0-9+/=%s]+):END")
        if encoded then return (encoded:gsub("%s","")) end
    end
end)
if block then rex.call("block.close",{session_id=sid,block_id=block}) end
if temporary then rex.call("session.destroy",{session_id=sid}) end
if not ok or not payload then error("History unavailable") end
return {data=payload}
