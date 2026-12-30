///|
let smtp_tls_server_script : String =
  #|import errno, socket, ssl, sys
  #|
  #|ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
  #|ctx.load_cert_chain("transport/testdata/tls/cert.pem", "transport/testdata/tls/key.pem")
  #|srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
  #|srv.bind(("127.0.0.1", 0))
  #|srv.listen(4)
  #|print(f"PORT {srv.getsockname()[1]}", flush=True)
  #|
  #|conn = None
  #|buf = bytearray()
  #|
  #|def encode_text(text):
  #|    return text.replace("\\", "\\\\").replace("\r", "\\r").replace("\n", "\\n")
  #|
  #|def decode_text(text):
  #|    out = []
  #|    i = 0
  #|    n = len(text)
  #|    while i < n:
  #|        if text[i] == "\\" and i + 1 < n:
  #|            nxt = text[i + 1]
  #|            if nxt == "r":
  #|                out.append("\r")
  #|            elif nxt == "n":
  #|                out.append("\n")
  #|            elif nxt == "\\":
  #|                out.append("\\")
  #|            else:
  #|                out.append("\\" + nxt)
  #|            i += 2
  #|        else:
  #|            out.append(text[i])
  #|            i += 1
  #|    return "".join(out)
  #|
  #|try:
  #|    while True:
  #|        raw_line = sys.stdin.readline()
  #|        if not raw_line:
  #|            break
  #|        cmd_line = raw_line.rstrip("\r\n")
  #|        try:
  #|            if cmd_line == "ACCEPT":
  #|                if conn is not None:
  #|                    conn.close()
  #|                conn, _ = srv.accept()
  #|                buf = bytearray()
  #|                print("OK", flush=True)
  #|            elif cmd_line == "STARTTLS":
  #|                conn = ctx.wrap_socket(conn, server_side=True)
  #|                print("OK", flush=True)
  #|            elif cmd_line.startswith("WRITE "):
  #|                payload = decode_text(cmd_line[6:]).encode("utf-8")
  #|                conn.sendall(payload)
  #|                print("OK", flush=True)
  #|            elif cmd_line == "READLINE":
  #|                while b"\r\n" not in buf:
  #|                    chunk = conn.recv(4096)
  #|                    if not chunk:
  #|                        break
  #|                    buf.extend(chunk)
  #|                idx = buf.find(b"\r\n")
  #|                if idx != -1:
  #|                    line = bytes(buf[:idx]).decode("utf-8")
  #|                    del buf[:idx + 2]
  #|                    print("LINE " + encode_text(line), flush=True)
  #|                elif len(buf) > 0:
  #|                    line = bytes(buf).decode("utf-8")
  #|                    buf.clear()
  #|                    print("LINE " + encode_text(line), flush=True)
  #|                else:
  #|                    print("EOF", flush=True)
  #|            elif cmd_line == "ASSERT_CLOSED":
  #|                conn.settimeout(1.0)
  #|                try:
  #|                    while True:
  #|                        chunk = socket.socket.recv(conn, 4096)
  #|                        if not chunk:
  #|                            break
  #|                except (ConnectionResetError, BrokenPipeError):
  #|                    pass
  #|                except OSError as exc:
  #|                    reset_codes = (errno.ECONNRESET, 54, 104, 10054)
  #|                    if exc.errno not in reset_codes and getattr(exc, "winerror", None) not in (10054, 64):
  #|                        raise
  #|                finally:
  #|                    conn.close()
  #|                    conn = None
  #|                    buf.clear()
  #|                print("OK", flush=True)
  #|            elif cmd_line == "QUIT":
  #|                print("OK", flush=True)
  #|                break
  #|            else:
  #|                print("ERR unknown command: " + cmd_line, flush=True)
  #|        except Exception as exc:
  #|            print("ERR " + encode_text(f"{type(exc).__name__}: {exc}"), flush=True)
  #|finally:
  #|    if conn is not None:
  #|        conn.close()
  #|    srv.close()

///|
struct SmtpTlsTestServer {
  port : Int32
  proc : @process.Process
}

///|
fn encode_tls_test_line(text : String) -> String {
  text
  .replace_all(old="\\", new="\\\\")
  .replace_all(old="\r", new="\\r")
  .replace_all(old="\n", new="\\n")
}

///|
fn decode_tls_test_line(text : StringView) -> String {
  let buf = StringBuilder()
  let chars = text.to_array()
  let mut i = 0
  while i < chars.length() {
    if chars[i] == '\\' && i + 1 < chars.length() {
      match chars[i + 1] {
        'r' => buf.write_char('\r')
        'n' => buf.write_char('\n')
        '\\' => buf.write_char('\\')
        other => {
          buf.write_char('\\')
          buf.write_char(other)
        }
      }
      i += 2
    } else {
      buf.write_char(chars[i])
      i += 1
    }
  }
  buf.to_string()
}

///|
fn parse_tls_test_port(text : StringView) -> Int32 raise {
  let mut value = 0
  let mut has_digit = false
  for ch in text {
    let code = ch.to_int()
    if code < '0'.to_int() || code > '9'.to_int() {
      fail("invalid TLS test server port: \{text}")
    }
    value = value * 10 + (code - '0'.to_int())
    has_digit = true
  }
  if !has_digit {
    fail("empty TLS test server port")
  }
  value
}

///|
async fn SmtpTlsTestServer::request(
  self : SmtpTlsTestServer,
  command : String,
) -> String {
  self.proc.stdin.text.write(command + "\n")
  match self.proc.stdout.text.read_line() {
    Some(line) =>
      if line.has_prefix("ERR ") {
        fail("TLS test server error: \{decode_tls_test_line(line[4:])}")
      } else {
        line
      }
    None => fail("TLS test server exited unexpectedly")
  }
}

///|
async fn SmtpTlsTestServer::accept(self : SmtpTlsTestServer) -> Unit {
  assert_eq(self.request("ACCEPT"), "OK")
}

///|
async fn SmtpTlsTestServer::starttls(self : SmtpTlsTestServer) -> Unit {
  assert_eq(self.request("STARTTLS"), "OK")
}

///|
async fn SmtpTlsTestServer::write(
  self : SmtpTlsTestServer,
  text : String,
) -> Unit {
  assert_eq(self.request("WRITE " + encode_tls_test_line(text)), "OK")
}

///|
async fn SmtpTlsTestServer::read_until_crlf(
  self : SmtpTlsTestServer,
) -> String? {
  let response = self.request("READLINE")
  if response == "EOF" {
    None
  } else if response.strip_prefix("LINE ") is Some(encoded) {
    Some(decode_tls_test_line(encoded))
  } else {
    fail("unexpected TLS test server response: \{response}")
  }
}

///|
async fn SmtpTlsTestServer::assert_tcp_closed(self : SmtpTlsTestServer) -> Unit {
  assert_eq(self.request("ASSERT_CLOSED"), "OK")
}

///|
async fn with_smtp_tls_test_server(
  f : async (SmtpTlsTestServer) -> Unit,
) -> Unit {
  @async.with_task_group() <| proc_group => {
    let python_exe = match @async.platform {
      Windows => "python"
      _ => "python3"
    }
    let proc = @process.spawn(
      proc_group,
      python_exe,
      ["-X", "utf8", "-u", "-c", smtp_tls_server_script],
      stdin=FeedFromParent,
      stdout=Collect,
      stderr=Inherit,
      accepted_exit_code=code => code == 0,
    )
    defer proc.stdin.close()
    defer proc.stdout.close()
    let port_line = match proc.stdout.text.read_line() {
      Some(line) => line
      None => fail("TLS test server exited before reporting port")
    }
    guard port_line.strip_prefix("PORT ") is Some(port_text) else {
      fail("unexpected TLS test server banner: \{port_line}")
    }
    let server : SmtpTlsTestServer = {
      port: parse_tls_test_port(port_text),
      proc,
    }
    errdefer proc.cancel()
    f(server)
    assert_eq(server.request("QUIT"), "OK")
    ignore(proc.wait())
  }
}

///|
async fn smtp_test_secure_hello(
  server : SmtpTlsTestServer,
  security : @transport.SmtpSecurity,
) -> Unit {
  if security == StartTls {
    server.write("220 localhost\r\n")
    assert_eq(server.read_until_crlf(), Some("EHLO localhost"))
    server.write("250-localhost\r\n250 STARTTLS\r\n")
    assert_eq(server.read_until_crlf(), Some("STARTTLS"))
    server.write("220 ready for TLS\r\n")
  }
  server.starttls()
  if security == Tls {
    server.write("220 localhost\r\n")
  }
  assert_eq(server.read_until_crlf(), Some("EHLO localhost"))
}

///|
fn smtp_test_secure_transport(
  server : SmtpTlsTestServer,
  security : @transport.SmtpSecurity,
  reuse_connection~ : Bool = true,
) -> @transport.SmtpTransport {
  @transport.SmtpTransport::new(
    @transport.SmtpConfig::new(
      "127.0.0.1",
      server.port,
      security~,
      tls_trust=InsecureNoVerify,
      retry_policy=@transport.SmtpRetryPolicy::new(max_retries=0),
      reuse_connection~,
    ),
  )
}

///|
async fn smtp_test_complete_secure_delivery(server : SmtpTlsTestServer) -> Unit {
  assert_eq(server.read_until_crlf(), Some("MAIL FROM:<sender@example.com>"))
  server.write("250 sender ok\r\n")
  assert_eq(server.read_until_crlf(), Some("RCPT TO:<reader@example.com>"))
  server.write("250 recipient ok\r\n")
  assert_eq(server.read_until_crlf(), Some("DATA"))
  server.write("354 send message\r\n")
  let mut saw_subject = false
  for ;; {
    let line = server.read_until_crlf()
    if line == Some(".") {
      break
    }
    assert_true(line is Some(_))
    if line == Some("Subject: Greetings") {
      saw_subject = true
    }
  }
  assert_true(saw_subject)
  server.write("250 queued\r\n")
}

///|
async fn smtp_test_secure_cancellation(
  security : @transport.SmtpSecurity,
  during_delivery~ : Bool,
) -> Unit {
  @async.with_timeout(10_000, () => {
    with_smtp_tls_test_server(server => {
      let transport = smtp_test_secure_transport(server, security)
      defer transport.close()
      let (envelope, _, encoded) = sample_message_native()
      @async.with_task_group() <| group => {
        {
          let sending = group.spawn(() => transport.send(envelope, encoded))
          server.accept()
          smtp_test_secure_hello(server, security)
          if during_delivery {
            server.write("250 localhost\r\n")
            assert_eq(
              server.read_until_crlf(),
              Some("MAIL FROM:<sender@example.com>"),
            )
          }
          // The command has arrived; leave its reply pending before cancelling.
          sending.cancel()
          try ignore(sending.wait()) catch {
            @async.WaitedTaskAlreadyCancelled => ()
            err => fail("unexpected send error: \{err.to_string()}")
          } noraise {
            _ => fail("expected cancelled send")
          }
          server.assert_tcp_closed()
        }
        // Reuse the same transport with retries disabled, proving cancellation
        // clears both the in-flight guard and the cached connection.
        let sending = group.spawn(() => transport.send(envelope, encoded))
        server.accept()
        smtp_test_secure_hello(server, security)
        server.write("250 localhost\r\n")
        smtp_test_complete_secure_delivery(server)
        assert_eq(sending.wait().accepted, envelope.rcpt_to)
        transport.close()
        server.assert_tcp_closed()
      }
    })
  })
}

///|
async fn smtp_test_secure_initialization_failure(
  security : @transport.SmtpSecurity,
) -> Unit {
  @async.with_timeout(10_000, () => {
    with_smtp_tls_test_server(server => {
      let transport = smtp_test_secure_transport(server, security)
      defer transport.close()
      let (envelope, _, encoded) = sample_message_native()
      @async.with_task_group() <| group => {
        let sending = group.spawn(
          () => transport.send(envelope, encoded),
          allow_failure=true,
        )
        server.accept()
        smtp_test_secure_hello(server, security)
        server.write("not an SMTP response\r\n")
        try ignore(sending.wait()) catch {
          @transport.SmtpClientError::InvalidResponse(_) => ()
          err => fail("unexpected initialization error: \{err.to_string()}")
        } noraise {
          _ => fail("expected initialization failure")
        }
        server.assert_tcp_closed()
      }
    })
  })
}

///|
async fn smtp_test_secure_close(
  security : @transport.SmtpSecurity,
  reuse_connection~ : Bool,
) -> Unit {
  @async.with_timeout(10_000, () => {
    with_smtp_tls_test_server(server => {
      let transport = smtp_test_secure_transport(
        server,
        security,
        reuse_connection~,
      )
      defer transport.close()
      let (envelope, _, encoded) = sample_message_native()
      @async.with_task_group() <| group => {
        if reuse_connection {
          let sending = group.spawn(() => transport.send(envelope, encoded))
          server.accept()
          smtp_test_secure_hello(server, security)
          server.write("250 localhost\r\n")
          smtp_test_complete_secure_delivery(server)
          assert_eq(sending.wait().accepted, envelope.rcpt_to)
          let second = group.spawn(() => transport.send(envelope, encoded))
          smtp_test_complete_secure_delivery(server)
          assert_eq(second.wait().accepted, envelope.rcpt_to)
          transport.close()
          transport.close()
          server.assert_tcp_closed()
        } else {
          for _ in 0..<2 {
            let sending = group.spawn(() => transport.send(envelope, encoded))
            server.accept()
            smtp_test_secure_hello(server, security)
            server.write("250 localhost\r\n")
            smtp_test_complete_secure_delivery(server)
            assert_eq(sending.wait().accepted, envelope.rcpt_to)
            // No explicit transport.close(): sending must release this socket.
            server.assert_tcp_closed()
          }
        }
      }
    })
  })
}

///|
async test "TLS cancellation during EHLO closes TCP and allows delivery after reconnect" {
  smtp_test_secure_cancellation(Tls, during_delivery=false)
}

///|
async test "TLS cancellation during delivery closes TCP and allows delivery after reconnect" {
  smtp_test_secure_cancellation(Tls, during_delivery=true)
}

///|
async test "STARTTLS cancellation during secure EHLO closes TCP and allows delivery after reconnect" {
  smtp_test_secure_cancellation(StartTls, during_delivery=false)
}

///|
async test "STARTTLS cancellation during delivery closes TCP and allows delivery after reconnect" {
  smtp_test_secure_cancellation(StartTls, during_delivery=true)
}

///|
async test "TLS initialization failure after handshake closes TCP" {
  smtp_test_secure_initialization_failure(Tls)
}

///|
async test "STARTTLS initialization failure after handshake closes TCP" {
  smtp_test_secure_initialization_failure(StartTls)
}

///|
async test "TLS reused connection closes TCP on explicit and repeated close" {
  smtp_test_secure_close(Tls, reuse_connection=true)
}

///|
async test "STARTTLS reused connection closes TCP on explicit and repeated close" {
  smtp_test_secure_close(StartTls, reuse_connection=true)
}

///|
async test "TLS delivery without connection reuse closes each TCP connection" {
  smtp_test_secure_close(Tls, reuse_connection=false)
}

///|
async test "STARTTLS delivery without connection reuse closes each TCP connection" {
  smtp_test_secure_close(StartTls, reuse_connection=false)
}
