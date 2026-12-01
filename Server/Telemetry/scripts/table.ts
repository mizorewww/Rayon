/** Rows as text columns; a column is right-aligned when every cell below its title is a number or "–". */
export function table(titles: string[], rows: (string | number)[][]): string {
  const cells = [titles, ...rows.map((row) => row.map(String))];
  const numeric = titles.map((_, i) => rows.length > 0 && rows.every((row) => /^(-?[\d,]+(\.\d+)?%?|–)$/.test(String(row[i]))));
  const widths = titles.map((_, i) => Math.max(...cells.map((row) => row[i].length)));
  const line = (row: string[]) =>
    row
      .map((cell, i) => (numeric[i] ? cell.padStart(widths[i]) : i === row.length - 1 ? cell : cell.padEnd(widths[i])))
      .join("  ");
  return [line(cells[0]), ...cells.slice(1).map(line)].join("\n");
}
