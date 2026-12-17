mod queries;
mod snapshot;
use rex_client::{CONTROL_TIMEOUT, Endpoint, Message, RexControl, open_terminal_stream};
use rustix::event::{PollFd, PollFlags, poll};
use rustix::io::Errno;
use serde_json::Value;
use std::io::{self, Write};

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<_> = std::env::args().collect();
    let [_, socket, session, block, cols, rows] = &args[..] else {
        return Err("expected socket session block columns rows".into());
    };
    let endpoint = Endpoint::parse(socket)?;
    let mut control = RexControl::connect(&endpoint, Some(CONTROL_TIMEOUT))?;
    control.attach(session)?;
    // A hidden desktop client may still own this block. Without ownership Rex
    // only records the requested dimensions and formats the other client's grid.
    control.own_block(session, block)?;
    // Match Renderer in Terminal.swift. Let Rex answer color probes immediately,
    // even before the local view has finished replaying a large screen.
    let themed = control.block_method(session, block, "set_theme", serde_json::json!({
        "scheme": "dark", "background": "#111418", "foreground": "#f3f5fa", "cursor": "#83dcce"
    })).is_ok();
    control.block_resize(session, block, cols.parse()?, rows.parse()?)?;
    let mut stream = open_terminal_stream(&endpoint, &mut control, session, block)?;
    // Rex sends a Ghostty snapshot before the raw PTY data. Get the equivalent
    // VT screen, keeping replay separate from live data to avoid terminal replies.
    stream.ws.set_timeouts(Some(CONTROL_TIMEOUT))?;
    let mut snapshot = snapshot::Snapshot::default();
    let tail = loop {
        match stream.ws.recv()? {
            Message::Binary(bytes) => {
                if let Some(rest) = snapshot.consume(&bytes)? {
                    break rest.to_vec();
                }
            }
            Message::Text(_) => continue,
            Message::Close { .. } => return Err("truncated Rex terminal snapshot".into()),
        }
    };
    let screen = control.block_method(
        session,
        block,
        "format",
        serde_json::json!({
            "format": "vt", "extra_cursor": true, "extra_modes": true, "extra_style": true,
            "extra_scrolling_region": true, "extra_hyperlink": true,
        }),
    )?;
    let frame = screen["content"].as_str().ok_or("missing Rex VT screen")?;
    let mut out = io::BufWriter::new(io::stdout());
    out.write_all(&u32::try_from(frame.len())?.to_be_bytes())?;
    out.write_all(frame.as_bytes())?;
    out.flush()?;
    stream.ws.set_timeouts(None)?;
    let mut queries = queries::Queries::new(themed);
    queries.forward(&tail, &mut out)?;
    out.flush()?;
    std::thread::spawn(move || {
        loop {
            match stream.ws.recv() {
                Ok(Message::Binary(b)) => {
                    if queries
                        .forward(&b, &mut out)
                        .and_then(|_| out.flush())
                        .is_err()
                    {
                        break;
                    }
                }
                Ok(Message::Text(_)) => continue,
                _ => break,
            }
        }
        std::process::exit(2);
    });
    // Control and terminal data use separate WebSockets. Even while the
    // keyboard is idle, Rex must receive pongs on the control connection.
    let stdin = io::stdin().lock();
    let mut buf = [0u8; 16384];
    let mut packet = Vec::new();
    loop {
        if !control.discard_pending() {
            return Err("Rex control connection closed".into());
        }
        let mut fds = [
            PollFd::new(&stdin, PollFlags::IN),
            PollFd::new(&control, PollFlags::IN),
        ];
        match poll(&mut fds, None) {
            Err(Errno::INTR) => continue,
            Err(err) => return Err(err.into()),
            Ok(_) if fds[0].revents().is_empty() => continue,
            Ok(_) => {}
        }
        // A large paste can span writes. Never block on the remainder of a
        // line, and consume every complete packet before polling again.
        let n = match rustix::io::read(&stdin, &mut buf[..]) {
            Ok(0) => return Ok(()),
            Ok(n) => n,
            Err(Errno::INTR) => continue,
            Err(err) => return Err(err.into()),
        };
        for part in buf[..n].split_inclusive(|&b| b == b'\n') {
            packet.extend_from_slice(part);
            if !part.ends_with(b"\n") {
                continue;
            }
            let msg: Value = serde_json::from_slice(&packet)?;
            packet.clear();
            if let Some(input) = msg["input"].as_str() {
                control.block_write(session, block, input)?;
            } else if let (Some(cols), Some(rows)) = (msg["cols"].as_u64(), msg["rows"].as_u64()) {
                control.block_resize(session, block, cols.try_into()?, rows.try_into()?)?;
            }
        }
    }
}
