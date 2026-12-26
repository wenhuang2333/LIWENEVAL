///|
/// Return wall-clock milliseconds via `moonbitlang/core/env`.
pub fn now_ms() -> Int64 {
  @env.now().reinterpret_as_int64()
}

///|
/// Read a UTF-8 file from the host filesystem via `moonbitlang/x/fs`.
pub fn read_text(path : String) -> Result[String, String] {
  Ok(@fs.read_file_to_string(path)) catch {
    err => Err("failed to read '\{path}': \{@debug.to_string(err)}")
  }
}

///|
/// Write a UTF-8 file to the host filesystem via `moonbitlang/x/fs`.
pub fn write_text(path : String, content : String) -> Result[Unit, String] {
  Ok(@fs.write_string_to_file(path, content)) catch {
    err => Err("failed to write '\{path}': \{@debug.to_string(err)}")
  }
}

///|
/// Read an OS environment variable via `moonbitlang/core/env`.
pub fn get_env(name : String) -> String? {
  @env.get_env_var(name)
}

///|
/// Detect whether ANSI output should be enabled (disabled when `NO_COLOR` is set).
pub fn is_tty() -> Bool {
  @env.get_env_var("NO_COLOR") is None
}
