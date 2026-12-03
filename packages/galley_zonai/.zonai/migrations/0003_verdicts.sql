CREATE TABLE "verdicts" (
  "id" TEXT PRIMARY KEY,
  "round" TEXT NOT NULL REFERENCES "rounds"("id"),
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "verdict" TEXT NOT NULL,
  "note" TEXT NOT NULL,
  "author" TEXT NOT NULL REFERENCES "users"("id"),
  "created" INTEGER NOT NULL
);

CREATE INDEX "verdicts_galley" ON "verdicts" ("galley");