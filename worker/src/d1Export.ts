import type { Sleep } from "./relay";

const EXPORT_RUNNING = "Currently processing a long-running export";
const RETRY_EVERY_MS = 200;
const GIVE_UP_AFTER_MS = 5_000;
const QUERY_METHODS: ReadonlySet<PropertyKey> = new Set(["first", "run", "all", "raw"]);

async function onceExportEnds<T>(sleep: Sleep, query: () => Promise<T>): Promise<T> {
  for (let waited = 0; ; waited += RETRY_EVERY_MS) {
    try {
      return await query();
    } catch (error) {
      const exportRunning = error instanceof Error && error.message.includes(EXPORT_RUNNING);
      if (!exportRunning || waited >= GIVE_UP_AFTER_MS) throw error;
      await sleep(RETRY_EVERY_MS);
    }
  }
}

/**
 * D1 refuses every query while it exports the database, which d1-backups does once a day for a few seconds.
 * The returned database repeats a refused query until the export ends, for up to five seconds.
 */
export function waitingOutExports(db: D1Database, sleep: Sleep): D1Database {
  const originals = new WeakMap<D1PreparedStatement, D1PreparedStatement>();

  function patient(statement: D1PreparedStatement): D1PreparedStatement {
    const proxy = new Proxy(statement, {
      get(target, property) {
        const member: unknown = Reflect.get(target, property, target);
        if (typeof member !== "function") return member;
        if (property === "bind") return (...values: unknown[]) => patient(target.bind(...values));
        if (QUERY_METHODS.has(property)) return (...args: unknown[]) => onceExportEnds(sleep, () => member.apply(target, args));
        return member.bind(target);
      },
    });
    originals.set(proxy, statement);
    return proxy;
  }

  return new Proxy(db, {
    get(target, property) {
      if (property === "prepare") return (sql: string) => patient(target.prepare(sql));
      if (property === "batch") {
        return (statements: D1PreparedStatement[]) =>
          onceExportEnds(sleep, () => target.batch(statements.map((statement) => originals.get(statement) ?? statement)));
      }
      const member: unknown = Reflect.get(target, property, target);
      return typeof member === "function" ? member.bind(target) : member;
    },
  });
}
