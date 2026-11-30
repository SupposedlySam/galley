CREATE TABLE "tries" (
  "id" TEXT PRIMARY KEY,
  "round" TEXT NOT NULL REFERENCES "rounds"("id"),
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "frame" TEXT NOT NULL,
  "screen" TEXT NOT NULL,
  "place" TEXT NOT NULL,
  "tapped" TEXT NOT NULL,
  "author" TEXT NOT NULL REFERENCES "users"("id"),
  "created" INTEGER NOT NULL
);

CREATE UNIQUE INDEX "tries_place" ON "tries" ("round", "screen", "place", "author");

CREATE INDEX "tries_galley" ON "tries" ("galley");