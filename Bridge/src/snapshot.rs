// Ghostty snapshot v1 starts with GHOSTSNP + u16 version. Each record is a
// little-endian u16 tag, u32 payload length, u32 checksum, then the payload.
// Rex can split anywhere (including within headers) and append stream bytes
// to the last message. Skip payloads by length, never by looking for text in them.
#[derive(Default)]
pub struct Snapshot {
    started: bool,
    header: [u8; 10],
    filled: usize,
    remaining: usize,
}

impl Snapshot {
    // Some(tail) marks the end of the snapshot, even when tail is empty.
    pub fn consume<'a>(&mut self, mut bytes: &'a [u8]) -> Result<Option<&'a [u8]>, &'static str> {
        while !bytes.is_empty() {
            if self.remaining != 0 {
                let n = bytes.len().min(self.remaining);
                self.remaining -= n;
                bytes = &bytes[n..];
                continue;
            }
            let n = bytes.len().min(self.header.len() - self.filled);
            self.header[self.filled..self.filled + n].copy_from_slice(&bytes[..n]);
            self.filled += n;
            bytes = &bytes[n..];
            if self.filled != self.header.len() {
                return Ok(None);
            }
            self.filled = 0;
            if !self.started {
                if &self.header != b"GHOSTSNP\x01\x00" {
                    return Err("unsupported Rex terminal snapshot");
                }
                self.started = true;
                continue;
            }
            let [a, b, c, d, e, f, ..] = self.header;
            let tag = u16::from_le_bytes([a, b]);
            self.remaining = u32::from_le_bytes([c, d, e, f]) as usize;
            if tag == 6 {
                if self.remaining != 0 {
                    return Err("invalid Rex terminal snapshot terminator");
                }
                return Ok(Some(bytes));
            }
        }
        Ok(None)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn split_headers_payload_and_live_suffix() {
        let mut data = b"GHOSTSNP\x01\x00".to_vec();
        // Include a false end record inside the binary cell data.
        let end = b"\x06\0\0\0\0\0\x3e\xeb\x53\x3e";
        data.extend_from_slice(b"\x03\0\x0a\0\0\0\0\0\0\0");
        data.extend_from_slice(end);
        data.extend_from_slice(end);
        for split in 0..=data.len() {
            let mut state = Snapshot::default();
            let partial = state.consume(&data[..split]).unwrap();
            if split == data.len() {
                assert_eq!(partial, Some(&[][..]));
            } else {
                assert!(partial.is_none());
                let live = "─ 中文".as_bytes();
                let rest = [&data[split..], live].concat();
                assert_eq!(state.consume(&rest).unwrap(), Some(live));
            }
        }
    }

    #[test]
    fn reject_invalid_or_unsupported_snapshots() {
        for header in [b"GHOSTSNP\x02\x00", b"not-a-blob"] {
            assert!(Snapshot::default().consume(header).is_err());
        }
        assert!(
            Snapshot::default()
                .consume(b"GHOSTSNP\x01\0\x06\0\x01\0\0\0\0\0\0\0")
                .is_err()
        );
    }
}
