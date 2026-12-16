mod queries;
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
    control.block_resize(session, block, cols.parse()?, rows.parse()?)?;
    let mut stream = open_terminal_stream(&endpoint, &mut control, session, block)?;
    // Rex sends a Ghostty snapshot before the raw PTY data. Get the equivalent
    // VT screen, keeping replay separate from live data to avoid terminal replies.
    stream.ws.set_timeouts(Some(CONTROL_TIMEOUT))?;
    match stream.ws.recv()? {
        Message::Binary(b) if b.starts_with(b"GHOSTSNP") => (),
        _ => return Err("unexpected Rex terminal snapshot".into()),
    }
    let frame = control.block_format_vt(session, block)?;
    let mut out = io::BufWriter::new(io::stdout());
    out.write_all(&u32::try_from(frame.len())?.to_be_bytes())?;
    out.write_all(frame.as_bytes())?;
    out.flush()?;
    stream.ws.set_timeouts(None)?;
    std::thread::spawn(move || {
        let mut queries = queries::Queries::default();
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
