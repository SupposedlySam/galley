CREATE TABLE "grants" (
  "id" TEXT PRIMARY KEY,
  "who" TEXT NOT NULL,
  "role" TEXT NOT NULL,
  "by" TEXT NOT NULL,
  "revoked" INTEGER NOT NULL,
  "created" INTEGER NOT NULL
);

CREATE INDEX "grants_who" ON "grants" ("who");