# Deploy a Quizmo release

The release contains a Linux **amd64/x86-64** backend image, including the
browser host/editor, player and TV clients. It is not an ARM64 image. Windows
Docker Desktop must use Linux containers. Active rooms live in memory;
restarts end games. Quiz libraries remain in the host browser's storage.

## Use the GitHub Container Registry

Copy `.env.example` to `.env`. Set `QUIZMO_DOMAIN` to your domain (no scheme or
path) and `QUIZMO_IMAGE` to the exact image reference from the GitHub Release,
for example `ghcr.io/owner/repository-server:1.1.0`. Pin a version rather than
`latest` for controlled upgrades.

From this deployment directory:

```sh
docker compose --env-file .env -f compose.yaml pull
docker compose --env-file .env -f compose.yaml up -d --no-build
docker compose --env-file .env -f compose.yaml logs -f
```

If the GHCR package is private, authenticate with a GitHub token with
`read:packages`, or use the release archive instead. A repository administrator
can make the package public in its package settings. Repository visibility
does not automatically make a new package public.

## Use the downloadable image archive (no GHCR login)

Download `quizmo-VERSION-docker-linux-amd64.tar.gz` and verify it against the
release's `SHA256SUMS.txt`. Import it with:

```sh
docker load --input quizmo-VERSION-docker-linux-amd64.tar.gz
```

Set `QUIZMO_IMAGE=quizmo-server:VERSION` in `.env`, then start without pulling
the Quizmo image or trying to build missing source files:

```sh
docker compose --env-file .env -f compose.yaml up -d --no-build --pull never
```

If Caddy is not installed locally yet, first run `docker compose pull caddy`.
The release ZIP contains these deployment files; application source code is
not needed when using `--no-build`.

## Network and TLS

Open `https://YOUR_DOMAIN`. Guests use room invitation links; TVs use their
`/tv` suffix. The same deployment works in a LAN with DNS and a valid HTTPS
certificate/reverse proxy. Internet exposure additionally requires suitable
DNS, firewall/router configuration and reachable TLS endpoints. The included
Caddy configuration automatically obtains public certificates; a private-only
LAN generally needs your own HTTPS setup or an appropriate DNS challenge.
Plain HTTP via a LAN IP is intentionally rejected; HTTP is only allowed for
localhost development.

Only Caddy publishes ports 80/443. Preserve its certificate volumes. Behind
your own reverse proxy, set `PUBLIC_ORIGIN=https://YOUR_DOMAIN`, forward HTTP
and WebSocket upgrades to container port 8080, and retain the security headers
from `Caddyfile`. Bind the backend's published port only on loopback or the
private interface used by that proxy. Never expose an unprotected HTTP port
directly to the internet. The backend health endpoint is `/api/health`.

### Key exchange

Caddy chooses the hybrid key exchange X25519MLKEM768 by itself when the other
side offers it. It protects recorded traffic from later quantum computers.
Measured on 30 December 2026 with Caddy 2.10.2: Chrome 159 gets TLS 1.3 with
X25519MLKEM768; a client without it (OpenSSL 3.2) gets TLS 1.3 with X25519, one
without TLS 1.3 gets TLS 1.2, and TLS 1.1 is refused. Encrypted rooms and fixed
meme sets do not depend on it: their keys never travel readable, whatever TLS
does. To see what your own server does, open it in Chrome, then the developer
tools → Security. To allow TLS 1.3 only, add `tls { protocols tls1.3 }` to the
site in the `Caddyfile`; very old TVs and phones then no longer connect.

## Room size

A room serves 128 devices (players, TVs and co-hosts together) unless
`QUIZMO_MAX_ROOM_DEVICES` in `.env` says otherwise: a whole number from 2 to
300. The relay refuses to start with any other value. The host's own setting
(Settings → advanced → "Geräte pro Raum") applies up to this number, never
beyond it; the smaller of the two wins.

The default stays 128 because nothing above it has been measured on a relay
in a container: the load test of `docs/performance.md` covers only a host on
a desktop computer over loopback. Every snapshot of a room passes the relay
once per device, so memory, CPU and outbound traffic grow with the room; raise
`mem_limit` and `cpus` of `compose.yaml` with care and test with your own
quiz before an event. The per-address quota for joining devices and the host
frame guard grow with the limit (300 joins/minute and 4096 frames/second up to
128 devices).

## Self-paced runs

Quizzes published for self-paced play live on the server until 30 days after
their deadline. They are stored in `QUIZMO_DATA_DIR` (`/data` in the image);
keep the `quizmo_data` volume of `compose.yaml` so runs survive updates.

## Encrypted rooms

Hosts can encrypt a room end to end (Settings → Experimental). The relay then
only passes on what it cannot read. Pictures of such a room are kept as
encrypted blocks in `QUIZMO_DATA_DIR/rooms` until the room ends, five minutes
after the host is gone, or until the relay starts again. `QUIZMO_ROOM_MEDIA_MB`
limits the space for all rooms together (empty = 4096, 0 = off). No change of
the reverse proxy is needed.

## Fixed meme sets (optional)

Meme-Party templates can stay on the server instead of being imported by every
host. They lie there **encrypted**: the server has no key, and neither names
nor file sizes say what is in there. A host whose app or browser has the key
plays them; guests get single pictures, in the local network from the host and
in encrypted internet rooms from the server.

Run the import tool on your own computer, never on the server, from a checkout
of the repository, with a `*.quizmo-memes.zip` archive or a folder of pictures:

```sh
dart run tool/import_meme_store.dart <archive-or-folder> out/memes --key memes.quizmo-key
```

* The first run creates `memes.quizmo-key` and `memes.quizmo-key.png` (the same
  key as a QR code). **Never copy them to the server** and never commit them.
  Whoever has the key can read all sets. If it is lost, only an import of the
  originals with a new key helps.
* Copy the content of `out/memes` to `QUIZMO_DATA_DIR/memes` (`/data/memes` in
  the image): enable the commented mount `./memes:/data/memes` of
  `compose.yaml` (readable by uid 10001), or
  `docker compose cp ./memes quizmo:/data/`. No restart is needed. When you
  update, copy the new files first and the catalog with them, then delete the
  old ones. **Once apps or bots change the sets on the server (below), never
  copy an older folder over it:** that would undo their changes. Import the
  sets into your app and upload them from there instead.
* On your own device: Settings → **Fixed meme sets on the server**, then choose
  the key file or the picture, or paste it. An app asks the server set up under
  **Your own Quizmo server**, a browser the server of its page.
* **Everybody else gets no key file.** On their device they tap **Ask to unlock
  this device** in the same place and send you the QR code it shows. You tap
  **Unlock another device**, read the picture and type in the number their
  device shows. Have it read out to you, by phone or in person, not in the chat
  that carried the code: this is what reveals a swapped code. The key travels
  over the server, sealed for this one device; neither the server nor somebody
  who saw the code can open it. The code lasts 10 minutes. A device unlocked
  this way cannot unlock others.
* **Browsers:** neither Quizmo nor the developer tools hand the key out again,
  but their Quizmo comes from the server every time. Somebody who takes over
  the server unnoticed could deliver a changed one that reads the sets as soon
  as an unlocked browser opens it. Unlock installed apps where you can. A stolen copy
  of the server alone stays unreadable either way.
* More imports with the same key add sets; a known set is replaced.
  `--replace-all` keeps only the sets of this import, `--prune` deletes blocks
  no set needs, `--dry-run` only checks.
* **Changing the key:** import everything again into a new folder with a new key
  file, replace the folder on the server, unlock the devices again. That is the
  only way to lock a device out: one that has the key keeps it.

**Coming from a version before 1.11.0:** the sets in `memes/catalog.json`,
`memes/sets` and `memes/i` were readable and are no longer served (`/memes/...`
answers 404; the relay warns at the start). Delete that folder on the server,
import the originals again as above and unlock the hosts' devices.

The relay serves single blocks at `/blocks/<id>` and, in a room, below the
address of the room, streamed from disk. It does not authenticate them; the
proxy's sign-in protects them like the rest of the site.

### Changing the sets from the app or with a bot

Installed apps and bots can upload and change the sets directly on the server.
It still has no key: they send finished encrypted blocks. Whoever wants to
change sets needs the key **and** a write token. Without tokens this way does
not exist (`/library/...` answers 404). Browsers never write.

1. Make one token per device and bot, so that you can take back a single one:
   `openssl rand -hex 32`. Put all of them into `.env`, names before the colon
   (letters, digits, `-`, `_`):

   ```sh
   QUIZMO_LIBRARY_TOKENS=laptop:<token>,phone:<token>,bot:<token>
   ```

   Then `docker compose up -d quizmo`. The start names who may write, never the
   tokens; a mistake in the setting stops the start. To lock one out, remove it
   and start again.
2. The folder must be writable for uid 10001. In the volume `quizmo_data` it
   is, unless you copied files there as root:
   `docker compose run --rm --user 0 --cap-add CHOWN --entrypoint chown quizmo -R 10001:10001 /data/memes`.
   For a mounted folder: `chown -R 10001:10001 memes`, without `:ro`.
3. The proxy must let `/library/` through without its sign-in and with larger
   requests. The three Caddyfiles here do that. In a configuration of your own
   add, before the block with the sign-in:

   ```caddy
   handle /library/* {
       request_body {
           max_size 210MB
       }
       reverse_proxy quizmo:8080
   }
   ```

   Everything else stays behind the sign-in. The answers say `no-transform`: a
   proxy that compresses them anyway breaks the check for simultaneous changes.
4. In the app: Settings → **Fixed meme sets on the server** → **Manage sets**,
   enter the token once. It stays in the secure storage of the device.

Check it from outside: `curl -i https://YOUR_DOMAIN/library/` must answer `401`
with `www-authenticate: Bearer`, not a redirect to a sign-in page.

* All sets together may take 10 GB; `QUIZMO_LIBRARY_GB` changes that. A single
  file may have 200 MB. After 60 wrong tokens within a minute the server answers
  further wrong ones with 429.
* Nothing is lost when an app and a bot change the sets at the same time.
* **Clean up storage** in the app removes pictures no set needs any more. The
  server refuses that for everything used within the last day and keeps removed
  files for another day, so that a running game loses nothing.
* **Restoring:** before the list of the sets is replaced, the server copies it to
  `/data/memes/versions/` (the last 20). When the list is damaged, copy the
  newest file there back to `/data/memes/`, without the dot and the number at
  the end of its name (still owned by uid 10001). Apps refuse a list that is
  older than the one they know: on one device that has the key file remove the
  key, choose it again, enter the token and rename a set. After that all others
  accept the list again. For a bot see its guide. Pictures that were cleaned up
  since are gone.
* Back up `/data/memes` like other data; it is worthless without the key.

The interface, for your own programs: `GET`, `HEAD`, `PUT` and `DELETE
/library/<id>` with `Authorization: Bearer <token>`. `GET` answers with an
`ETag`. `PUT` needs `If-None-Match: *` for a new block (201, or 412 when it
exists) or `If-Match: <ETag>` to replace one (204, or 412 when somebody else
changed it), otherwise 428. `DELETE` answers 204, 404, or 409 while the block
is younger than a day. 413 means too large, 507 no room. `GET /library/` lists
the ids and sizes, `used` and `limit`.

## Camera for the room code

Phones scan the room code of an encrypted room in the browser. The page may use
the camera only when the proxy sends `Permissions-Policy` with
`camera=(self)`, as the three Caddyfiles here do since 1.12.0. With `camera=()`
from an older copy, replace it and reload Caddy; until then guests pick a
photo or a screenshot of the code instead.

## Basic Auth with QR access links (optional)

To keep a deployment private, use `Caddyfile.basic-auth` instead of
`Caddyfile`. Every visitor without access gets the usual Basic Auth prompt.
Quizmo adds `?quizmo_key=<QUIZMO_ACCESS_KEY>` to invitation and TV links (and
therefore to their QR codes); Caddy trades that parameter for a 12 hour
`HttpOnly` cookie, so guests never type the password and the WebSocket works
in every mobile and desktop browser.

1. Generate a key with 32 to 128 characters of `A-Z a-z 0-9 _ -`, e.g.
   `openssl rand -base64 48 | tr '+/' '-_' | tr -d '='`, and a password hash
   with `docker run --rm caddy:2.10.2-alpine caddy hash-password`.
2. Set `QUIZMO_ACCESS_KEY`, `QUIZMO_BASIC_AUTH_USER` and
   `QUIZMO_BASIC_AUTH_HASH` in `.env` (write every `$` of the hash as `$$`).
3. Pass `QUIZMO_ACCESS_KEY`, `QUIZMO_BASIC_AUTH_USER` and
   `QUIZMO_BASIC_AUTH_HASH` to the `caddy` service and mount
   `./Caddyfile.basic-auth:/etc/caddy/Caddyfile:ro`. The `quizmo` service
   already reads `QUIZMO_ACCESS_KEY`; the relay refuses to start with an
   invalid key.

Anyone holding an invitation can open the site until the cookie expires, so
treat the key like a guest password and rotate it (new key in `.env`, restart
both services) when a link leaked. Keep the key different from the Basic Auth
password. Without `QUIZMO_ACCESS_KEY` links stay unchanged.

## Google sign-in (optional)

To let only named people in, put Google sign-in in front of the whole site
instead of Basic Auth. Everybody (host, players, TV) signs in with a Google
account, and only the addresses in `google-auth-emails.txt` pass. The relay
itself stays unchanged: [oauth2-proxy](https://oauth2-proxy.github.io/oauth2-proxy/)
does the sign-in and Caddy asks it before every request, including the
WebSocket of a game and the encrypted blocks.

1. In the Google Cloud console create an OAuth client of type "Web
   application" (an existing project is fine; a client of its own keeps the
   consent screen and the secret separate from other apps). Authorized
   redirect URI: `https://YOUR_DOMAIN/oauth2/callback`.
2. In `.env` set `QUIZMO_GOOGLE_CLIENT_ID`, `QUIZMO_GOOGLE_CLIENT_SECRET` and
   `QUIZMO_GOOGLE_COOKIE_SECRET` (`openssl rand -base64 32 | tr '+/' '-_'`).
   Leave `QUIZMO_ACCESS_KEY` unset: an invitation link must not open the site
   on its own.
3. Copy `google-auth-emails.example.txt` to `google-auth-emails.txt` and list
   one allowed address per line. The file is not committed.
4. Start with both files:
   `docker compose -f compose.yaml -f compose.google-auth.yaml up -d`.

Changing the list needs `docker compose restart oauth2-proxy`. A sign-in lasts
`QUIZMO_GOOGLE_SESSION` (a week by default); a running game keeps its
connection, a reconnect after that time asks for a new sign-in. Players open
the invitation link or QR code as before and are sent through Google once.
`/api/health` stays reachable without a session for monitoring. Pin
`QUIZMO_OAUTH2_PROXY_IMAGE` to a current release of oauth2-proxy.

Behind a Caddy that already serves other sites, do not use
`compose.google-auth.yaml` as it is: add the `oauth2-proxy` service to the
network of that Caddy and copy the site block of `Caddyfile.google-auth` into
its Caddyfile.

For local-only development without TLS:

```sh
docker run --rm -p 127.0.0.1:8080:8080 -e PUBLIC_ORIGIN=http://localhost:8080 quizmo-server:VERSION
```

Open exactly `http://localhost:8080`. Other devices cannot use this loopback-only
example. Hosting is invitation-based, not account-authenticated; treat room
links as secrets and use a suitable proxy/firewall/rate limiting for public
deployments.
