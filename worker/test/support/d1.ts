import { Database, type SQLQueryBindings } from "bun:sqlite";
import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const MIGRATIONS_DIR = join(import.meta.dir, "..", "..", "migrations");

type Binding = SQLQueryBindings;

function toBinding(value: unknown): Binding {
  if (value === null || typeof value === "string" || typeof value === "number" || typeof value === "bigint") {
    return value;
  }
  if (typeof value === "boolean") return value ? 1 : 0;
  throw new TypeError(`D1 cannot bind ${typeof value}`);
}

function meta(changes: number) {
  return { changes, duration: 0, last_row_id: 0, changed_db: changes > 0, size_after: 0, rows_read: 0, rows_written: changes };
}

export const EXPORT_RUNNING = "D1_ERROR: Currently processing a long-running export.";

class ShimStatement {
  constructor(
    private readonly sqlite: Database,
    private readonly admit: () => void,
    private readonly sql: string,
    private readonly params: Binding[] = [],
  ) {}

  bind(...values: unknown[]): ShimStatement {
    return new ShimStatement(this.sqlite, this.admit, this.sql, values.map(toBinding));
  }

  async first<T>(column?: string): Promise<T | null> {
    this.admit();
    const row = this.sqlite.query<Record<string, unknown>, Binding[]>(this.sql).get(...this.params);
    if (row === null) return null;
    return (column === undefined ? row : row[column]) as T;
  }

  async all<T>() {
    this.admit();
    const results = this.sqlite.query<T, Binding[]>(this.sql).all(...this.params);
    return { success: true as const, results, meta: meta(0) };
  }

  async run<T>() {
    this.admit();
    const { changes } = this.sqlite.query(this.sql).run(...this.params);
    return { success: true as const, results: [] as T[], meta: meta(changes) };
  }

  runSync(): number {
    return this.sqlite.query(this.sql).run(...this.params).changes;
  }
}

export class D1Shim {
  readonly sqlite: Database;
  /** How many more queries a running export refuses, as D1 does until the export ends. */
  exportRefusals = 0;
  refused = 0;

  constructor() {
    this.sqlite = new Database(":memory:");
    this.sqlite.exec("PRAGMA foreign_keys = ON");
    for (const file of readdirSync(MIGRATIONS_DIR).filter((name) => name.endsWith(".sql")).sort()) {
      this.sqlite.exec(readFileSync(join(MIGRATIONS_DIR, file), "utf8"));
    }
  }

  private admit(): void {
    if (this.exportRefusals === 0) return;
    this.exportRefusals -= 1;
    this.refused += 1;
    throw new Error(EXPORT_RUNNING);
  }

  prepare(sql: string): ShimStatement {
    return new ShimStatement(this.sqlite, () => this.admit(), sql);
  }

  async batch(statements: ShimStatement[]) {
    this.admit();
    const run = this.sqlite.transaction(() => statements.map((statement) => statement.runSync()));
    return run().map((changes) => ({ success: true as const, results: [], meta: meta(changes) }));
  }

  async exec(sql: string) {
    this.sqlite.exec(sql);
    return { count: 1, duration: 0 };
  }

  asD1(): D1Database {
    return this as unknown as D1Database;
  }
}
