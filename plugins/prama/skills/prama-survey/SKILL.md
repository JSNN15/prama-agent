---
name: prama-survey
description: Survey this host (repositories, services, timers, cron jobs, containers, ports, web sites, privileges) and reconcile it with the ecosystem map. Use when onboarding a host, when the session context says a folder is not in the map, before planning work that spans applications, or when asked what runs on a server.
---

# Survey a host and reconcile it with the map

The survey only reads. Do not stop, restart, install or edit anything on the host while doing this. Do
not open `.env` files, key files or credential stores. The survey counts `.env` files; that is enough.

## 1. Read the host

```bash
sv=$(mktemp -d)/survey.json                          # a private scratch file
prama-agent survey --json > "$sv"
prama-agent survey                                   # the same, as a readable host card
prama-agent eco check --survey "$sv"
```

The default search roots are `/opt /srv /var/www $HOME`. Use `--roots "<dir> …"` when the person keeps
projects somewhere else.

## 2. Look for these specific things

For each one, write what you found and where.

1. **Repositories not in the map.** For each, read its README, CLAUDE.md, docs/, compose files and
   `.env.example`, never `.env`. Find out what it is, what it exposes and what it uses:
   - HTTP routes;
   - database tables or schemas;
   - queues and topics;
   - files other systems read;
   - other hosts named in its configuration examples.
2. **Applications in the map that the survey does not find** at their `path`: moved, removed, or a wrong path.
3. **Services, timers and cron entries with no application.** A cron job or a synchroniser is part of the
   ecosystem. Give it an application file (`kind: cron` / `kind: sync`), or add it to the `crons` of the
   application it belongs to.
4. **Shared databases.** A database or table more than one application touches is a contract. List it
   under `exposes` of its owner and under `consumes` of the others.
5. **Production risks** (report them, do not fix them):
   - uncommitted changes in a production checkout;
   - a database port listening on all addresses;
   - services running from a home folder;
   - a container serving a repository's folder through a bind mount: a change there is a deploy. Write the
     real path under that application's `deploy:` (for example `git pull, then docker restart web`) and how
     to check it under `verify:`, and say whether a zone points there;
   - a user in `docker`, `sudo` or similar groups;
   - repositories with no documentation.
6. **Drift between documents.** The map, a project's README and the documentation project disagree about
   a host, a path or a dependency.

## 3. Update the map

- One `apps/<id>.md` per application, and `hosts/<id>.md` for this host. The format is in the map's
  README.md. Keep the front matter factual and short. The body says what the application is for, in a
  few lines, and links the project's own documentation.
- Put a fact in the map once. If a README repeats it, suggest replacing the copy with a link to the map
  instead of keeping both.
- `prama-agent eco check` must report no errors.
- Commit on a branch of the map's repository and open a pull request. On a production map, never push
  to the default branch.

## 4. Report

- What the survey found.
- What you added or changed in the map.
- The production risks.
- The questions only the person can answer, such as which of two documents is right, or who owns a cron
  job.
