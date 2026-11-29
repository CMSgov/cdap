import './styles.css'
import '@uswds-tailwind/compat/auto'

import * as duckdb from '@duckdb/duckdb-wasm';
import duckdb_wasm from '@duckdb/duckdb-wasm/dist/duckdb-mvp.wasm?url';
import mvp_worker from '@duckdb/duckdb-wasm/dist/duckdb-browser-mvp.worker.js?url';
// Exception-handling worker
import duckdb_wasm_next from '@duckdb/duckdb-wasm/dist/duckdb-eh.wasm?url';
import eh_worker from '@duckdb/duckdb-wasm/dist/duckdb-browser-eh.worker.js?url';


const MANUAL_BUNDLES = {
  mvp: {
    mainModule: duckdb_wasm,
    mainWorker: mvp_worker,
  },
  eh: {
    mainModule: duckdb_wasm_next,
    // mainWorker: new URL('@duckdb/duckdb-wasm/dist/duckdb-browser-eh.worker.js', import.meta.url).toString(),
    mainWorker: eh_worker
  },
};

class Duck {
  constructor(conn, db, worker) {
    this.conn = conn;
    this.db = db;
    this.worker = worker;
  }
}

export async function Init() {
  // Select a bundle based on browser checks
  const bundle = await duckdb.selectBundle(MANUAL_BUNDLES);
  // Instantiate the asynchronus version of DuckDB-wasm
  const worker = new Worker(bundle.mainWorker);
  const logger = new duckdb.ConsoleLogger();
  const db = new duckdb.AsyncDuckDB(logger, worker);
  await db.instantiate(bundle.mainModule, bundle.pthreadWorker);
  const conn = await db.connect(); // Connect to db
  return new Duck(conn, db, worker)
}

export async function Cleanup(quacker) {
  // 5. Clean up resources when finished
  await quacker.conn.close();
  await quacker.db.terminate();
  quacker.worker.terminate();
}

export async function RunQuery(quacker, theQuery) {
  const result = await quacker.conn.query(theQuery);
  console.log(result);
  // 4. Convert result to JSON objects
  const rows = result.toArray().map((row) => row.toJSON());
  console.log(rows);
  return rows;
}

