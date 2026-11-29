CREATE TABLE "events" (
  "id" TEXT PRIMARY KEY,
  "mark" TEXT NOT NULL REFERENCES "marks"("id"),
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "seq" INTEGER NOT NULL,
  "kind" TEXT NOT NULL,
  "answer" TEXT NOT NULL,
  "commit" TEXT NOT NULL,
  "note" TEXT NOT NULL,
  "author" TEXT NOT NULL REFERENCES "users"("id"),
  "created" INTEGER NOT NULL
);

CREATE TABLE "files" (
  "id" TEXT PRIMARY KEY,
  "round" TEXT NOT NULL REFERENCES "rounds"("id"),
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "path" TEXT NOT NULL,
  "sha256" TEXT NOT NULL,
  "size" INTEGER NOT NULL,
  "created" INTEGER NOT NULL
);

CREATE TABLE "finishes" (
  "id" TEXT PRIMARY KEY,
  "round" TEXT NOT NULL REFERENCES "rounds"("id"),
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "placements" TEXT NOT NULL,
  "created" INTEGER NOT NULL
);

CREATE TABLE "galleys" (
  "id" TEXT PRIMARY KEY,
  "name" TEXT NOT NULL,
  "owner" TEXT NOT NULL REFERENCES "users"("id"),
  "created" INTEGER NOT NULL
);

CREATE TABLE "invites" (
  "id" TEXT PRIMARY KEY,
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "email" TEXT NOT NULL,
  "created" INTEGER NOT NULL
);

CREATE TABLE "marks" (
  "id" TEXT PRIMARY KEY,
  "round" TEXT NOT NULL REFERENCES "rounds"("id"),
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "frame" TEXT NOT NULL,
  "anchor" TEXT NOT NULL,
  "pin" TEXT NOT NULL,
  "note" TEXT NOT NULL,
  "author" TEXT NOT NULL REFERENCES "users"("id"),
  "created" INTEGER NOT NULL
);

CREATE TABLE "members" (
  "id" TEXT PRIMARY KEY,
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "user" TEXT NOT NULL REFERENCES "users"("id"),
  "role" TEXT NOT NULL,
  "alias" TEXT NOT NULL,
  "revoked" INTEGER NOT NULL,
  "created" INTEGER NOT NULL
);

CREATE TABLE "rounds" (
  "id" TEXT PRIMARY KEY,
  "galley" TEXT NOT NULL REFERENCES "galleys"("id"),
  "number" INTEGER NOT NULL,
  "frames" TEXT NOT NULL,
  "manifest" TEXT NOT NULL,
  "created" INTEGER NOT NULL
);

CREATE TABLE "users" (
  "id" TEXT PRIMARY KEY,
  "email" TEXT NOT NULL,
  "is_verified" INTEGER NOT NULL,
  "created" INTEGER NOT NULL,
  CONSTRAINT "users_email_lowercase" CHECK ("email" = LOWER("email"))
);

CREATE TABLE "visits" (
  "id" TEXT PRIMARY KEY,
  "member" TEXT NOT NULL REFERENCES "members"("id"),
  "over" TEXT NOT NULL,
  "latest" INTEGER NOT NULL,
  "before" INTEGER,
  "created" INTEGER NOT NULL
);

CREATE UNIQUE INDEX "events_mark_seq" ON "events" ("mark", "seq");

CREATE INDEX "events_galley" ON "events" ("galley");

CREATE UNIQUE INDEX "files_round_path" ON "files" ("round", "path");

CREATE INDEX "files_sha256" ON "files" ("sha256");

CREATE UNIQUE INDEX "finishes_round" ON "finishes" ("round");

CREATE INDEX "finishes_galley" ON "finishes" ("galley");

CREATE UNIQUE INDEX "invites_galley_email" ON "invites" ("galley", "email");

CREATE INDEX "invites_email" ON "invites" ("email");

CREATE INDEX "marks_galley" ON "marks" ("galley");

CREATE INDEX "marks_round" ON "marks" ("round");

CREATE UNIQUE INDEX "members_galley_user" ON "members" ("galley", "user");

CREATE INDEX "members_user" ON "members" ("user");

CREATE UNIQUE INDEX "rounds_galley_number" ON "rounds" ("galley", "number");

CREATE UNIQUE INDEX "users.id_unique" ON "users" ("id");

CREATE UNIQUE INDEX "users.email_unique" ON "users" ("email");

CREATE UNIQUE INDEX "visits_member_over" ON "visits" ("member", "over");