///|
// Never substitute U+FFFD on decoding errors. Its actual UTF-8 encoding
// is legal rule text. Preserve BOMs here for the per-file line parser.
fn decode_rule_bytes(bytes : BytesView) -> Result[String, String] {
  let text = @utf8.decode(bytes, ignore_bom=false) catch {
    _ => return Err("invalid UTF-8 in rule file")
  }
  if text.contains("\u{0000}") {
    Err("NUL byte in rule file")
  } else {
    Ok(text)
  }
}

///|
fn read_text_file(path : String) -> Result[String, String] {
  let mut result = Err("missing rule file content")
  let error = host_read_file(path, bytes => result = decode_rule_bytes(bytes[:]))
  if error == "" {
    result
  } else {
    Err(error)
  }
}

///|
// Defer only a possible partial scalar. The strict decoder checks its
// validity on the next read (including a truncated sequence at EOF).
fn rule_tail_length(bytes : BytesView) -> Int32 {
  match bytes {
    [.., 0xc2..<=0xf4] => 1
    [.., 0xe0..<=0xf4, 0x80..<=0xbf] => 2
    [.., 0xf0..<=0xf4, 0x80..<=0xbf, 0x80..<=0xbf] => 3
    _ => 0
  }
}

///|
fn open_rule_reader() -> (String, ((String) -> Unit)?) -> Result[Unit, String] {
  let read = host_rule_reader()
  (file, emit) => {
    let mut invalid = ""
    let error = read(file, (bytes, eof) => {
      let tail = if eof { 0 } else { rule_tail_length(bytes[:]) }
      match decode_rule_bytes(bytes[:bytes.length() - tail]) {
        Err(reason) => {
          invalid = reason
          -1
        }
        Ok(text) => {
          // Validate skipped scopes too, without feeding the rule parser.
          if text != "" && emit is Some(write) {
            write(text)
          }
          tail
        }
      }
    })
    if invalid != "" {
      Err(invalid)
    } else if error != "" {
      Err(error)
    } else {
      Ok(())
    }
  }
}
