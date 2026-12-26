///|
priv struct StubTokenCounter {}

///|
impl @ports.TokenCounter for StubTokenCounter with fn count_tokens(_self, text) {
  (text.length() + 3) / 4
}

///|
test "ports traits can be implemented and used polymorphically" {
  let counter : &@ports.TokenCounter = StubTokenCounter::{ }
  assert_eq(counter.count_tokens("hello moonbit"), 4)
  let frame = @ports.McpFrame::{
    id: Some("1"),
    method_name: "tools/call",
    params: Json({ "name": "read_file" }),
  }
  assert_eq(frame.method_name, "tools/call")
}
