import { openDB, type IDBPDatabase } from "idb";

const DB_NAME = "kh-offline";
const DB_VERSION = 3;
const SNAPSHOT_STORE = "snapshot";
const QUEUE_STORE = "mutation-queue";
const FAILED_STORE = "failed-mutations";

let dbPromise: Promise<IDBPDatabase> | undefined;

function getDb() {
  dbPromise ??= openDB(DB_NAME, DB_VERSION, {
    upgrade(db, oldVersion, _newVersion, tx) {
      if (oldVersion === 1) {
        tx.objectStore(SNAPSHOT_STORE).clear();
        tx.objectStore(QUEUE_STORE).clear();
      }
      if (!db.objectStoreNames.contains(SNAPSHOT_STORE)) {
        db.createObjectStore(SNAPSHOT_STORE);
      }
      if (!db.objectStoreNames.contains(QUEUE_STORE)) {
        db.createObjectStore(QUEUE_STORE, {
          keyPath: "seq",
          autoIncrement: true,
        });
      }
      if (!db.objectStoreNames.contains(FAILED_STORE)) {
        db.createObjectStore(FAILED_STORE, { keyPath: "seq" });
      }
    },
  });
  return dbPromise;
}

/** The full hydrated dataset, cached so the app opens instantly offline. */
export async function saveSnapshot(data: unknown) {
  const db = await getDb();
  const snapshot = data as { members?: Record<string, unknown>[] };
  const safe = snapshot?.members
    ? {
        ...snapshot,
        members: snapshot.members.map((member) => ({ ...member, pin: null })),
      }
    : data;
  await db.put(SNAPSHOT_STORE, safe, "all");
}

export async function loadSnapshot<T>(): Promise<T | undefined> {
  const db = await getDb();
  return db.get(SNAPSHOT_STORE, "all");
}

export type MutableTable =
  | "members"
  | "sections"
  | "tasks"
  | "chores"
  | "chore_completions"
  | "attachments"
  | "family_events"
  | "activity_log"
  | "ai_suggestions"
  | "ai_private_messages";

export type QueuedMutation = {
  seq?: number;
  table: MutableTable;
  op: "insert" | "update" | "rpc";
  payload: Record<string, unknown>;
  match?: Record<string, unknown>;
  rpcName?: string;
  createdAt: string;
  /** Replay attempts that ended in a temporary error. */
  attempts?: number;
  /** Why the server refused it (failed-mutations only). */
  failure?: string;
};

/** Fired on window whenever the queue or the failed list changes (see useSyncStatus). */
export const SYNC_CHANGED_EVENT = "kh-sync-changed";
function notifySyncChanged() {
  if (typeof window !== "undefined") window.dispatchEvent(new Event(SYNC_CHANGED_EVENT));
}

export async function enqueueMutation(mutation: Omit<QueuedMutation, "seq">) {
  const db = await getDb();
  await db.add(QUEUE_STORE, mutation);
  notifySyncChanged();
}

export async function updateQueuedMutation(mutation: QueuedMutation) {
  const db = await getDb();
  await db.put(QUEUE_STORE, mutation);
}

/** Moves a mutation the server refused out of the queue, so it no longer blocks the ones after it. */
export async function moveToFailed(mutation: QueuedMutation, failure: string) {
  if (mutation.seq === undefined) return;
  const db = await getDb();
  const tx = db.transaction([QUEUE_STORE, FAILED_STORE], "readwrite");
  await tx.objectStore(FAILED_STORE).put({ ...mutation, failure });
  await tx.objectStore(QUEUE_STORE).delete(mutation.seq);
  await tx.done;
  notifySyncChanged();
}

export async function listFailedMutations(): Promise<QueuedMutation[]> {
  const db = await getDb();
  return db.getAll(FAILED_STORE);
}

export async function discardFailedMutation(seq: number) {
  const db = await getDb();
  await db.delete(FAILED_STORE, seq);
  notifySyncChanged();
}

/** Puts a failed mutation back at the end of the queue for another try. */
export async function requeueFailedMutation(seq: number) {
  const db = await getDb();
  const failed = (await db.get(FAILED_STORE, seq)) as QueuedMutation | undefined;
  if (!failed) return;
  const { seq: _old, failure: _failure, ...rest } = failed;
  void _old;
  void _failure;
  const tx = db.transaction([QUEUE_STORE, FAILED_STORE], "readwrite");
  await tx.objectStore(QUEUE_STORE).add({ ...rest, attempts: 0 });
  await tx.objectStore(FAILED_STORE).delete(seq);
  await tx.done;
  notifySyncChanged();
}

export async function syncCounts(): Promise<{ pending: number; failed: number }> {
  const db = await getDb();
  const [pending, failed] = await Promise.all([db.count(QUEUE_STORE), db.count(FAILED_STORE)]);
  return { pending, failed };
}

export async function listQueuedMutations(): Promise<QueuedMutation[]> {
  const db = await getDb();
  return db.getAll(QUEUE_STORE);
}

export async function removeQueuedMutation(seq: number) {
  const db = await getDb();
  await db.delete(QUEUE_STORE, seq);
  notifySyncChanged();
}
