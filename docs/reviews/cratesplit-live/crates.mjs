function isCanonicalDecimal(value) {
  return value.length > 0 && value.length <= 7 &&
    !/[^0-9]/.test(value) && (value.length === 1 || value[0] !== '0');
}

const args = process.argv.slice(2);
const [items, capacity] = args.map(Number);

if (args.length !== 2 || !args.every(isCanonicalDecimal) ||
    items > 1000000 || capacity < 1 || capacity > 1000000) {
  process.stderr.write('Invalid input\n');
  process.exitCode = 2;
} else {
  const full = Math.floor(items / capacity);
  const loose = items % capacity;
  const crates = full + (loose > 0 ? 1 : 0);
  process.stdout.write(`full=${full} loose=${loose} crates=${crates}\n`);
}
