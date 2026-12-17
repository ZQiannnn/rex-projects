mod queries;
mod snapshot;
use rex_client::{CONTROL_TIMEOUT, Endpoint, Message, RexControl, open_terminal_stream};
use serde_json::Value;
use std::io::{self, BufRead, Write};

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
            "extra_scrolling_region": true,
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
    for line in io::stdin().lock().lines() {
        let msg: Value = serde_json::from_str(&line?)?;
        if let Some(input) = msg["input"].as_str() {
            control.block_write(session, block, input)?;
        } else if let (Some(cols), Some(rows)) = (msg["cols"].as_u64(), msg["rows"].as_u64()) {
            control.block_resize(session, block, cols.try_into()?, rows.try_into()?)?;
        }
        control.take_events();
    }
    Ok(())
}
