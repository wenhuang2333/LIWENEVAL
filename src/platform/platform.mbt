///|
let mem_files : @hashmap.HashMap[String, String] = HashMap([])

///|
let mem_env : @hashmap.HashMap[String, String] = HashMap([])

///|
let mem_clock_ms : Ref[Int64] = Ref(0L)

///|
/// Return the current timestamp in milliseconds.
/// The default virtual implementation uses an in-memory deterministic clock.
pub fn now_ms() -> Int64 {
  mem_clock_ms.val
}

///|
/// Read a UTF-8 text file by path from the platform filesystem.
pub fn read_text(path : String) -> Result[String, String] {
  match mem_files.get(path) {
    Some(content) => Ok(content)
    None => Err("file not found: \{path}")
  }
}

///|
/// Write UTF-8 text content to the platform filesystem.
pub fn write_text(path : String, content : String) -> Result[Unit, String] {
  if path.is_empty() {
    Err("cannot write to empty path")
  } else {
    mem_files.set(path, content)
    Ok(())
  }
}

///|
/// Lookup an environment variable from the platform runtime.
pub fn get_env(name : String) -> String? {
  mem_env.get(name)
}

///|
/// Whether stdout is attached to an interactive terminal.
/// Default pure-memory implementation returns false for deterministic output.
pub fn is_tty() -> Bool {
  false
}
