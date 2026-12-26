///|
priv enum TokKind {
  Ident(String)
  Var(String)
  StrLit(String)
  IntLit(Int32)
  At
  LParen
  RParen
  LBrace
  RBrace
  LBracket
  RBracket
  Comma
  Colon
  Semicolon
  Dot
  Bang
  AndAnd
  OrOr
  Arrow
  Iff
  Eq
  EqEq
  BangEq
  Lt
  Le
  Gt
  Ge
  TildeEq
  Eof
}

///|
priv struct Token {
  kind : TokKind
  span : Span
}

///|
fn tokenize(src : String) -> (Array[Token], Array[Diagnostic]) {
  let chars = src.to_array()
  let n = chars.length()
  let tokens : Array[Token] = []
  let diags : Array[Diagnostic] = []
  let mut i = 0
  let mut line = 1
  let mut col = 1

  while i < n {
    let c = chars[i]
    if c == ' ' || c == '\t' || c == '\r' {
      i += 1
      col += 1
    } else if c == '\n' {
      i += 1
      line += 1
      col = 1
    } else if c == '/' && i + 1 < n && chars[i + 1] == '/' {
      while i < n && chars[i] != '\n' {
        i += 1
        col += 1
      }
    } else if c == '"' || c == '\'' {
      let quote = c
      let start = i
      let start_line = line
      let start_col = col
      i += 1
      col += 1
      let buf = StringBuilder()
      let mut closed = false
      while i < n {
        let ch = chars[i]
        if ch == '\\' && i + 1 < n {
          i += 1
          col += 1
          let esc = chars[i]
          match esc {
            'n' => buf.write_char('\n')
            't' => buf.write_char('\t')
            '\\' => buf.write_char('\\')
            '"' => buf.write_char('"')
            '\'' => buf.write_char('\'')
            other => {
              buf.write_char('\\')
              buf.write_char(other)
            }
          }
          i += 1
          col += 1
        } else if ch == quote {
          i += 1
          col += 1
          closed = true
          break
        } else if ch == '\n' {
          break
        } else {
          buf.write_char(ch)
          i += 1
          col += 1
        }
      }
      if !closed {
        diags.push({
          code: "E101",
          severity: Error,
          message: "unterminated string literal",
          span: { start, end: i, line: start_line, col: start_col, },
          hint: Some("add closing quote before end of line"),
        })
      } else {
        tokens.push({
          kind: StrLit(buf.to_string()),
          span: { start, end: i, line: start_line, col: start_col, },
        })
      }
    } else if c == '$' {
      let start = i
      let start_col = col
      i += 1
      col += 1
      let buf = StringBuilder()
      buf.write_char('$')
      while i < n && is_ident_cont(chars[i]) {
        buf.write_char(chars[i])
        i += 1
        col += 1
      }
      tokens.push({
        kind: Var(buf.to_string()),
        span: { start, end: i, line, col: start_col, },
      })
    } else if is_digit(c) {
      let start = i
      let start_col = col
      let mut val = 0
      while i < n && is_digit(chars[i]) {
        val = val * 10 + (chars[i].to_int() - '0'.to_int())
        i += 1
        col += 1
      }
      tokens.push({
        kind: IntLit(val),
        span: { start, end: i, line, col: start_col, },
      })
    } else if is_ident_start(c) {
      let start = i
      let start_col = col
      let buf = StringBuilder()
      while i < n && is_ident_cont(chars[i]) {
        buf.write_char(chars[i])
        i += 1
        col += 1
      }
      tokens.push({
        kind: Ident(buf.to_string()),
        span: { start, end: i, line, col: start_col, },
      })
    } else {
      let start = i
      let start_col = col
      let next = if i + 1 < n { Some(chars[i + 1]) } else { None }
      let (kind_opt, advance) : (TokKind?, Int32) = match (c, next) {
        ('-', Some('>')) => (Some(Arrow), 2)
        ('<', Some('-')) =>
          if i + 2 < n && chars[i + 2] == '>' {
            (Some(Iff), 3)
          } else {
            (Some(Lt), 1)
          }
        ('&', Some('&')) => (Some(AndAnd), 2)
        ('|', Some('|')) => (Some(OrOr), 2)
        ('=', Some('=')) => (Some(EqEq), 2)
        ('!', Some('=')) => (Some(BangEq), 2)
        ('<', Some('=')) => (Some(Le), 2)
        ('>', Some('=')) => (Some(Ge), 2)
        ('~', Some('=')) => (Some(TildeEq), 2)
        ('@', _) => (Some(At), 1)
        ('(', _) => (Some(LParen), 1)
        (')', _) => (Some(RParen), 1)
        ('{', _) => (Some(LBrace), 1)
        ('}', _) => (Some(RBrace), 1)
        ('[', _) => (Some(LBracket), 1)
        (']', _) => (Some(RBracket), 1)
        (',', _) => (Some(Comma), 1)
        (':', _) => (Some(Colon), 1)
        (';', _) => (Some(Semicolon), 1)
        ('.', _) => (Some(Dot), 1)
        ('!', _) => (Some(Bang), 1)
        ('=', _) => (Some(Eq), 1)
        ('<', _) => (Some(Lt), 1)
        ('>', _) => (Some(Gt), 1)
        _ => (None, 1)
      }
      i += advance
      col += advance
      match kind_opt {
        Some(k) =>
          tokens.push({
            kind: k,
            span: { start, end: i, line, col: start_col, },
          })
        None =>
          diags.push({
            code: "E101",
            severity: Error,
            message: "unexpected character '\{c}'",
            span: { start, end: i, line, col: start_col, },
            hint: None,
          })
      }
    }
  }
  tokens.push({ kind: Eof, span: { start: n, end: n, line, col, }, })
  (tokens, diags)
}

///|
fn is_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_ident_start(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

///|
fn is_ident_cont(c : Char) -> Bool {
  is_ident_start(c) || is_digit(c)
}
