// B5 Baseline: Real Idiomatic Effect v4 Application (effect@4.2.0)
// Exercises all core Effect parity workloads from SCOPE.md & EXAMPLES.md §§2–5:
//   1. Dependency injection layers (Context.Service + Layer.sync/Layer.effect)
//   2. Typed error handling + narrowing (Data.TaggedError + Effect.fail + Effect.catchTags)
//   3. Scoped resource acquisition & deterministic LIFO cleanup (Effect.acquireRelease + Effect.scoped)
//   4. Structured concurrency (Effect.all record shape with concurrency + Effect.retry + Effect.timeoutOption)

import * as Context from "effect/Context";
import * as Data from "effect/Data";
import * as Effect from "effect/Effect";
import * as Layer from "effect/Layer";
import * as Option from "effect/Option";

// ---------------------------------------------------------------------------
// Typed domain errors (matching EXAMPLES.md §2 & §5)
// ---------------------------------------------------------------------------

class InvalidId extends Data.TaggedError("InvalidId") {}
class NotFound extends Data.TaggedError("NotFound") {}
class Banned extends Data.TaggedError("Banned") {}
class Timeout extends Data.TaggedError("Timeout") {}
class Disconnected extends Data.TaggedError("Disconnected") {}
class PostTransient extends Data.TaggedError("PostTransient") {}

// ---------------------------------------------------------------------------
// Services (Context.Service — Effect v4 canonical service tags)
// ---------------------------------------------------------------------------

const Cache = Context.Service("Cache");
const Database = Context.Service("Database");
const Logger = Context.Service("Logger");
const Users = Context.Service("Users");
const Posts = Context.Service("Posts");
const Alerts = Context.Service("Alerts");

// ---------------------------------------------------------------------------
// Layers (Dependency-wired DI graph)
// ---------------------------------------------------------------------------

const MemoryCacheLive = Layer.sync(Cache, () => {
  const store = new Map();
  return {
    get: (key) => Effect.sync(() => Option.fromUndefinedOr(store.get(key))),
    set: (key, user) =>
      Effect.sync(() => {
        store.set(key, user);
      }),
  };
});

const TestDbLive = Layer.succeed(Database, {
  queryUser: (id) => {
    if (id === 1) return Effect.succeed({ id: 1, name: "Ada", email: "ada@example.com" });
    if (id === 2) return Effect.succeed({ id: 2, name: "Grace", email: "grace@example.com" });
    if (id === 3) return Effect.succeed({ id: 3, name: "Linus", email: "linus@example.com" });
    if (id === 4) return Effect.fail(new Banned({ reason: "tos" }));
    if (id === 9) return Effect.fail(new Timeout({}));
    if (id === 10) return Effect.fail(new Disconnected({}));
    return Effect.fail(new NotFound({ id }));
  },
});

function makeCountingLoggerLayer(counter) {
  return Layer.succeed(Logger, {
    info: (_msg) =>
      Effect.sync(() => {
        counter.count += 1;
      }),
  });
}

const CachedUsersLive = Layer.effect(
  Users,
  Effect.gen(function* () {
    const db = yield* Database;
    const cache = yield* Cache;
    const logger = yield* Logger;
    return {
      find: (id) =>
        Effect.gen(function* () {
          const key = `user:${id}`;
          const hit = yield* cache.get(key);
          if (Option.isSome(hit)) {
            return hit.value;
          }
          const user = yield* db.queryUser(id);
          yield* cache.set(key, user);
          yield* logger.info(`cached ${user.name}`);
          return user;
        }),
    };
  })
);

const FlakyPostsLive = Layer.succeed(Posts, {
  byUser: (_id, attempt) =>
    Effect.gen(function* () {
      yield* Effect.yieldNow;
      attempt.count += 1;
      if (attempt.count < 2) {
        return yield* Effect.fail(new PostTransient({}));
      }
      return [
        { id: 1, title: "p1" },
        { id: 2, title: "p2" },
      ];
    }),
});

const LiveAlertsLive = Layer.succeed(Alerts, {
  unread: (_id) =>
    Effect.gen(function* () {
      yield* Effect.yieldNow;
      return [{ text: "welcome" }];
    }),
});

function buildAppLayer(logCounter) {
  const loggerLayer = makeCountingLoggerLayer(logCounter);
  const baseLayers = Layer.mergeAll(TestDbLive, MemoryCacheLive, loggerLayer);
  const usersLayer = CachedUsersLive.pipe(Layer.provide(baseLayers));
  return Layer.mergeAll(baseLayers, usersLayer, FlakyPostsLive, LiveAlertsLive);
}

// ---------------------------------------------------------------------------
// Workload 1 & 2: Typed Error Handling + Narrowing (EXAMPLES.md §§2–3)
// ---------------------------------------------------------------------------

function loadProfile(id) {
  return Effect.gen(function* () {
    if (id <= 0) {
      return yield* Effect.fail(new InvalidId({ id }));
    }
    const users = yield* Users;
    return yield* users.find(id);
  });
}

function loadOrGuest(id) {
  return loadProfile(id).pipe(
    Effect.catchTags({
      InvalidId: () => Effect.succeed({ id: 0, name: "guest", email: "" }),
      NotFound: () => Effect.succeed({ id: 0, name: "guest", email: "" }),
      Banned: (e) => Effect.succeed({ id: 0, name: `banned:${e.reason}`, email: "" }),
    })
  );
}

function scoreUser(u) {
  let tag = 3;
  if (u.name === "guest") tag = 5;
  else if (u.name === "banned:tos") tag = 11;
  return u.id * 10 + tag;
}

const LOOKUP_CYCLE = [1, 2, 3, 1, 0, 4, 77, 9, 10, 2];

function runDiAndErrors(logCounter) {
  return Effect.gen(function* () {
    let score = 0;
    for (let rep = 0; rep < 20; rep += 1) {
      for (let i = 0; i < LOOKUP_CYCLE.length; i += 1) {
        const id = LOOKUP_CYCLE[i];
        const step = yield* loadOrGuest(id).pipe(
          Effect.map(scoreUser),
          Effect.catchTags({
            Timeout: () => Effect.succeed(100),
            Disconnected: () => Effect.succeed(200),
          })
        );
        score += step;
      }
    }
    return score + logCounter.count * 7;
  });
}

// ---------------------------------------------------------------------------
// Workload 3: Scoped Resource Acquisition & LIFO Cleanup (EXAMPLES.md §4)
// ---------------------------------------------------------------------------

function pushTrace(trace, code) {
  trace.hash = (trace.hash * 31 + code) % 1000003;
}

function importBatch(url, rows, trace) {
  if (rows.length === 0) {
    return Effect.succeed(0);
  }
  return Effect.scoped(
    Effect.gen(function* () {
      const logger = yield* Logger;
      // Outer finalizer registered first -> runs SECOND (LIFO)
      yield* Effect.addFinalizer(() =>
        Effect.gen(function* () {
          pushTrace(trace, 2);
          yield* logger.info("import finished");
        })
      );
      // Inner resource acquired second -> closes FIRST (LIFO)
      const conn = yield* Effect.acquireRelease(
        Effect.sync(() => ({ url, open: true })),
        (c) =>
          Effect.sync(() => {
            c.open = false;
            pushTrace(trace, 1);
          })
      );
      let count = 0;
      for (let i = 0; i < rows.length; i += 1) {
        const row = rows[i];
        if (row === "") {
          return yield* Effect.fail(new Disconnected({}));
        }
        yield* logger.info(`writing ${row} to ${conn.url}`);
        count += 1;
      }
      return count;
    })
  );
}

const GOOD_ROWS = ["r1", "r2", "r3", "r4"];
const BAD_ROWS = ["r1", "r2", ""];
const EMPTY_ROWS = [];

function runScopedResources(logCounter) {
  return Effect.gen(function* () {
    const trace = { hash: 17 };
    let total = 0;
    for (let rep = 0; rep < 20; rep += 1) {
      const a = yield* importBatch("db://main", GOOD_ROWS, trace).pipe(
        Effect.catchTag("Disconnected", () => Effect.succeed(-1))
      );
      const b = yield* importBatch("db://err", BAD_ROWS, trace).pipe(
        Effect.catchTag("Disconnected", () => Effect.succeed(-1))
      );
      const c = yield* importBatch("db://empty", EMPTY_ROWS, trace).pipe(
        Effect.catchTag("Disconnected", () => Effect.succeed(-1))
      );
      total += a + b + c;
    }
    return total + trace.hash + logCounter.count;
  });
}

// ---------------------------------------------------------------------------
// Workload 4: Structured Concurrency (EXAMPLES.md §5)
// ---------------------------------------------------------------------------

function fetchDashboard(userId) {
  return Effect.gen(function* () {
    const users = yield* Users;
    const posts = yield* Posts;
    const alerts = yield* Alerts;
    const postAttempt = { count: 0 };
    return yield* Effect.all(
      {
        user: Effect.andThen(Effect.yieldNow, () => users.find(userId)),
        posts: posts.byUser(userId, postAttempt).pipe(Effect.retry({ times: 2 })),
        notifications: alerts.unread(userId).pipe(Effect.timeoutOption("500 millis")),
      },
      { concurrency: "unbounded" }
    );
  });
}

const DASH_IDS = [1, 2, 3, 99];

function runStructuredConcurrency() {
  return Effect.gen(function* () {
    let score = 0;
    for (let rep = 0; rep < 10; rep += 1) {
      for (let i = 0; i < DASH_IDS.length; i += 1) {
        const uid = DASH_IDS[i];
        const step = yield* fetchDashboard(uid).pipe(
          Effect.map((d) => {
            const alertCount = Option.match(d.notifications, {
              onNone: () => 0,
              onSome: (xs) => xs.length,
            });
            return d.user.id * 100 + d.posts.length * 10 + alertCount;
          }),
          Effect.catchTags({
            NotFound: (e) => Effect.succeed(e.id),
            Banned: () => Effect.succeed(-1),
            Timeout: () => Effect.succeed(-2),
            Disconnected: () => Effect.succeed(-3),
            PostTransient: () => Effect.succeed(-4),
          })
        );
        score += step;
      }
    }
    return score;
  });
}

// ---------------------------------------------------------------------------
// Entrypoint
// ---------------------------------------------------------------------------

export async function bench() {
  const logCounter = { count: 0 };
  const program = Effect.gen(function* () {
    const diScore = yield* runDiAndErrors(logCounter);
    const resScore = yield* runScopedResources(logCounter);
    const concScore = yield* runStructuredConcurrency();
    return diScore + resScore + concScore;
  }).pipe(Effect.provide(buildAppLayer(logCounter)));

  return Effect.runPromise(program);
}
