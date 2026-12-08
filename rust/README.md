# rust

Small, dependency-free Rust tools.

## portcheck

Checks whether one or more TCP ports are reachable, in parallel, and reports
the connect time. Useful in scripts and health checks.

### Requirements

- Rust toolchain (`cargo`) to build

### Build

```bash
cd portcheck
cargo build --release
# binary: target/release/portcheck
```

### Usage

```bash
portcheck [--timeout MS] HOST:PORT [HOST:PORT ...]
```

| Option | Description |
| --- | --- |
| `-t, --timeout MS` | Connect timeout per target in milliseconds, default `2000`. |
| `-h, --help` | Show usage. |

### Example

```text
$ portcheck --timeout 500 example.com:443 localhost:5672
OPEN    example.com:443                23 ms
CLOSED  localhost:5672                 127.0.0.1:5672: Connection refused (os error 111)
```

### Exit codes

| Code | Meaning |
| --- | --- |
| `0` | All targets open. |
| `1` | At least one target closed or unreachable. |
| `2` | Usage error. |
