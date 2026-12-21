function isValidInteger(value, minimum) {
  return value.length > 0 &&
    !/[^0-9]/.test(value) &&
    (value === '0' || value[0] !== '0') &&
    Number(value) >= minimum &&
    Number(value) <= 1_000_000;
}

const args = process.argv.slice(2);

if (args.length !== 2 || !isValidInteger(args[0], 0) || !isValidInteger(args[1], 1)) {
  process.stderr.write('Invalid input\n');
  process.exitCode = 2;
} else {
  const [items, capacity] = args.map(Number);
  const full = Math.floor(items / capacity);
  const loose = items % capacity;
  const crates = full + (loose > 0 ? 1 : 0);

  process.stdout.write(`full=${full} loose=${loose} crates=${crates}\n`);
}
