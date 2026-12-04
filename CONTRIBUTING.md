# Contributing

Thanks for helping make these boxes run better. The most valuable contribution is **data from your hardware**.

## Report your results

Open a [hardware report](../../issues/new?template=hardware-report.yml) with:

- the box model, BIOS version and power adapter;
- the drives (model numbers and firmware, from `smartctl -i`);
- the OS and version (TrueNAS SCALE release, ShredOS version);
- what you changed, and what you measured: cold-boot result, peak power if you have a meter, ports at `max_performance`, temperatures.

Reports that *didn't* work are just as useful: say so plainly.

## Changes to scripts

- Keep the scripts' style: they print their version, default to a read-only report, and change something only with `--apply`. Every change is reversible.
- Bump the script's `VERSION` and add a line to [CHANGELOG.md](CHANGELOG.md).
- Run `shellcheck -S warning` and `bash -n` before opening a pull request (CI runs both).
- `patch-shredos-stick.sh` runs on macOS's bash 3.2: no `declare -A`, `mapfile`, `${v,,}` or other bash 4 features.
- State facts you can back up: a source line in the kernel or tool source, a vendor document, or a measurement you took. Say what you did not verify.

## Changes to docs

Plain, specific language. A number with its unit and how it was measured beats an adjective.
