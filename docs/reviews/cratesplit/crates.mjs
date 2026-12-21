function parseInteger(value, minimum) {
  if (value.length === 0 || value.length > 7 || /[^0-9]/.test(value)) {
    return NaN;
  }
  if (value.length > 1 && value.startsWith('0')) {
    return NaN;
  }

  const number = Number(value);
  return number >= minimum && number <= 1000000 ? number : NaN;
}

const args = process.argv.slice(2);

if (args.length !== 2) {
  process.stderr.write('Invalid input\n');
  process.exitCode = 2;
} else {
  const items = parseInteger(args[0], 0);
  const capacity = parseInteger(args[1], 1);

  if (Number.isNaN(items) || Number.isNaN(capacity)) {
    process.stderr.write('Invalid input\n');
    process.exitCode = 2;
  } else {
    const full = Math.floor(items / capacity);
    const loose = items % capacity;
    const crates = full + (loose > 0 ? 1 : 0);

    process.stdout.write(`full=${full} loose=${loose} crates=${crates}\n`);
  }
}
