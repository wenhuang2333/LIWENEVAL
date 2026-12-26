///|
fn main {
  let raw_args = @env.args()
  let argv_arr : Array[String] = []
  for i in 1..<raw_args.length() {
    argv_arr.push(raw_args[i])
  }
  let outcome = @cli.run_cli(
    ReadOnlyArray::from_array(argv_arr),
    @env.get_env_vars(),
  )
  if !outcome.stdout.is_empty() {
    let trimmed = if outcome.stdout.has_suffix("\n") {
      outcome.stdout[0:outcome.stdout.length() - 1].to_owned()
    } else {
      outcome.stdout
    }
    println(trimmed)
  }
  if !outcome.stderr.is_empty() {
    let trimmed = if outcome.stderr.has_suffix("\n") {
      outcome.stderr[0:outcome.stderr.length() - 1].to_owned()
    } else {
      outcome.stderr
    }
    println(trimmed)
  }
  if outcome.exit_code != 0 {
    @env.exit(outcome.exit_code)
  }
}
