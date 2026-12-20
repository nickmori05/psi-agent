export CARGO_HOME := $(CURDIR)/.cargo

.PHONY: run build check selftest browse shot clean

run:
	cargo run -p psi-server -- serve

selftest:
	cargo run -p psi-server -- selftest

browse:
	cargo run -p psi-server -- browse $(URL)

shot:
	cargo run -p psi-server -- shot $(URL) $(OUT)

build:
	cargo build --release -p psi-server

check:
	cargo check --workspace

clean:
	cargo clean
