// Rex Server already answers these queries on the PTY. Forwarding them to
// a second VT emulator would send the extra reply to the next shell prompt.
// Filter only server-owned requests in live output, never keyboard or paste
// input. Leave OSC palette queries, rendering and input-mode changes intact.
#[derive(Default)]
pub struct Queries {
    pending: Vec<u8>,
}

fn server_handles(body: &[u8]) -> bool {
    match body {
        b"c" | b"0c" | b">c" | b">0c" | b"5n" | b"6n" | b"?u" => true,
        _ => body
            .strip_prefix(b"?")
            .and_then(|rest| rest.strip_suffix(b"$p"))
            .is_some_and(|mode| !mode.is_empty() && mode.iter().all(u8::is_ascii_digit)),
    }
}

impl Queries {
    pub fn forward(&mut self, bytes: &[u8], out: &mut impl std::io::Write) -> std::io::Result<()> {
        let mut start = 0;
        for (i, &b) in bytes.iter().enumerate() {
            if b == 0x1b {
                out.write_all(&bytes[start..i])?;
                out.write_all(&self.pending)?;
                self.pending.clear();
                self.pending.push(b);
            } else if self.pending.is_empty() {
                continue;
            } else if self.pending.len() == 1 && b == b'[' {
                self.pending.push(b);
            } else {
                self.pending.push(b);
                if self.pending.starts_with(b"\x1b[") {
                    if (0x20..=0x3f).contains(&b) && self.pending.len() < 32 {
                        start = i + 1;
                        continue;
                    }
                    if server_handles(&self.pending[2..]) {
                        self.pending.clear();
                    }
                }
                out.write_all(&self.pending)?;
                self.pending.clear();
            }
            start = i + 1;
        }
        out.write_all(&bytes[start..])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fragmented_queries_are_answered_only_by_rex() {
        let src = "❯\x1b[c\x1b[0c\x1b[>c\x1b[>0c\x1b[6n\x1b[5n\x1b[?u\x1b[?2004$pend";
        for size in 1..=src.len() {
            let mut filter = Queries::default();
            let mut output = Vec::new();
            for part in src.as_bytes().chunks(size) {
                filter.forward(part, &mut output).unwrap();
            }
            assert_eq!(output, "❯end".as_bytes());
        }
    }

    #[test]
    fn preserve_text_modes_colors_and_replies() {
        let src = "62;22c\x1b[?62;22c\x1b[?2004h\x1b[1;38;2;53;120;150m中文\x1b[0m\x1b]10;?\x07\x1b[>1u\x1b[?1049h\x1b\x1b[2J";
        for size in 1..=src.len() {
            let mut filter = Queries::default();
            let mut output = Vec::new();
            for part in src.as_bytes().chunks(size) {
                filter.forward(part, &mut output).unwrap();
            }
            assert_eq!(output, src.as_bytes());
        }
    }
}
