const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { test } = require('node:test');
const {
  parseReleaseNote, planReleaseNotes, downloadBlock, releaseBody,
} = require('./release_notes.cjs');

// Approved examples only ever exist here, in memory: files in release-notes/
// are approved by a human, never by a test or an agent.
const note = ({ version = '1.9.0', approved = true, body = '## Neu\n- Etwas Neues' } = {}) =>
  `---\nversion: ${version}\napproved: ${approved}\n---\n\n${body}\n`;

const files = (entries) => (name) => (name in entries ? entries[name] : null);

const approvedFiles = files({
  '1.9.0.md': note(),
  '1.9.0.en.md': note({ body: '## New\n- Something new' }),
});

const release = { version: '1.9.0', build: '143', containerImage: 'ghcr.io/o/quizmo-server:1.9.0', channel: 'latest' };

test('reads head and body, also with Windows line ends, a BOM and approvedBy', () => {
  assert.deepEqual(parseReleaseNote(note()), {
    version: '1.9.0', approved: true, approvedBy: null, body: '## Neu\n- Etwas Neues',
  });
  const windows = '﻿---\r\nversion: 1.9.0\r\napproved: false\r\napprovedBy: Ada L.\r\n---\r\n\r\nText\r\n';
  assert.deepEqual(parseReleaseNote(windows), {
    version: '1.9.0', approved: false, approvedBy: 'Ada L.', body: 'Text',
  });
});

test('broken files are rejected with a reason, approval is never guessed', () => {
  const broken = {
    'no head': '## Neu\n- x',
    'open head': '---\nversion: 1.9.0\napproved: true\n\n## Neu',
    'no version': '---\napproved: true\n---\nText',
    'bad version': '---\nversion: 1.9\napproved: true\n---\nText',
    'no approved': '---\nversion: 1.9.0\n---\nText',
    'approved yes': '---\nversion: 1.9.0\napproved: yes\n---\nText',
    'approved True': '---\nversion: 1.9.0\napproved: True\n---\nText',
    'approved quoted': '---\nversion: 1.9.0\napproved: "true"\n---\nText',
    'approved twice': '---\nversion: 1.9.0\napproved: false\napproved: true\n---\nText',
    'unknown key': '---\nversion: 1.9.0\naproved: true\napproved: false\n---\nText',
    'no colon': '---\nversion 1.9.0\napproved: true\n---\nText',
    'empty body': '---\nversion: 1.9.0\napproved: true\n---\n\n  \n',
    'build marker': note({ body: 'Text <!-- quizmo-build: 1 -->' }),
    'notes marker': note({ body: '<!-- quizmo-notes:de -->' }),
  };
  for (const [name, source] of Object.entries(broken)) {
    assert.throws(() => parseReleaseNote(source), Error, name);
  }
});

test('production publishes with both languages approved', () => {
  const plan = planReleaseNotes({ version: '1.9.0', beta: false, read: approvedFiles });
  assert.equal(plan.status, 'approved');
  assert.equal(plan.german.body, '## Neu\n- Etwas Neues');
  assert.equal(plan.english.body, '## New\n- Something new');
});

test('production stops without files, with a draft, one language or a broken file', () => {
  const cases = {
    missing: [{}, /release-notes\/1\.9\.0\.md is missing/],
    'english missing': [{ '1.9.0.md': note() }, /release-notes\/1\.9\.0\.en\.md is missing/],
    'german draft': [
      { '1.9.0.md': note({ approved: false }), '1.9.0.en.md': note() },
      /release-notes\/1\.9\.0\.md is a draft/,
    ],
    'english draft': [
      { '1.9.0.md': note(), '1.9.0.en.md': note({ approved: false }) },
      /release-notes\/1\.9\.0\.en\.md is a draft/,
    ],
    broken: [{ '1.9.0.md': 'no head', '1.9.0.en.md': note() }, /1\.9\.0\.md is not valid/],
    'other version': [
      { '1.9.0.md': note({ version: '1.8.0' }), '1.9.0.en.md': note() },
      /states version 1\.8\.0/,
    ],
  };
  for (const [name, [entries, message]] of Object.entries(cases)) {
    assert.throws(
      () => planReleaseNotes({ version: '1.9.0', beta: false, read: files(entries) }),
      (error) => message.test(error.message) &&
        /Production release 1\.9\.0 stopped/.test(error.message) &&
        /approved: true/.test(error.message),
      name,
    );
    assert.throws(
      () => releaseBody({ ...release, beta: false, read: files(entries) }), message, name,
    );
  }
});

test('approved notes of another version never count', () => {
  const other = files({ '1.8.0.md': note({ version: '1.8.0' }), '1.8.0.en.md': note({ version: '1.8.0' }) });
  assert.throws(() => planReleaseNotes({ version: '1.9.0', beta: false, read: other }));
});

test('beta publishes a draft, and a hint without usable files', () => {
  const drafts = files({
    '1.9.0.md': note({ approved: false }),
    '1.9.0.en.md': note({ approved: false, body: '## New\n- Something new' }),
  });
  assert.equal(planReleaseNotes({ version: '1.9.0', beta: true, read: drafts }).status, 'draft');
  assert.equal(planReleaseNotes({ version: '1.9.0', beta: true, read: approvedFiles }).status, 'approved');
  for (const entries of [{}, { '1.9.0.md': note() }, { '1.9.0.md': 'broken', '1.9.0.en.md': note() }]) {
    const plan = planReleaseNotes({ version: '1.9.0', beta: true, read: files(entries) });
    assert.equal(plan.status, 'missing');
    assert.ok(plan.problems.length > 0);
  }
});

test('invalid arguments fail instead of publishing something', () => {
  assert.throws(() => planReleaseNotes({ version: '1.9.0-beta', beta: true, read: approvedFiles }));
  assert.throws(() => planReleaseNotes({ version: '1.9.0', beta: 'false', read: approvedFiles }));
  for (const change of [{ build: '' }, { build: '0' }, { build: 'x' }, { containerImage: '' }, { channel: '' }]) {
    assert.throws(() => releaseBody({ ...release, ...change, beta: false, read: approvedFiles }));
  }
});

test('the download block keeps its text and the build marker of the update check', () => {
  // Exactly the text releases had before the patch notes (release.yml).
  assert.equal(
    downloadBlock({ containerImage: 'ghcr.io/o/quizmo-server:1.9.0', channel: 'latest', build: '143' }),
    'Downloads: Windows x64 Setup, Windows portable ZIP, self-signed Android APK, Linux amd64 Docker image archive and Docker deployment ZIP. Container: ghcr.io/o/quizmo-server:1.9.0 (also available with tag latest). Verify downloads with SHA256SUMS.txt. The Windows installer is not code-signed; SmartScreen may warn. See the deployment ZIP README for Docker setup. <!-- quizmo-build: 143 -->',
  );
});

test('production text: notes on top, then downloads and exactly one build marker', () => {
  const body = releaseBody({ ...release, beta: false, read: approvedFiles });
  const order = [
    '## Was ist neu in Quizmo 1.9.0',
    '<!-- quizmo-notes:de -->\n## Neu\n- Etwas Neues\n<!-- /quizmo-notes:de -->',
    '<summary>English</summary>',
    '<!-- quizmo-notes:en -->\n## New\n- Something new\n<!-- /quizmo-notes:en -->',
    'Downloads: Windows x64 Setup',
    'SHA256SUMS.txt',
    'SmartScreen may warn',
    '<!-- quizmo-build: 143 -->',
  ].map((part) => body.indexOf(part));
  assert.ok(order.every((index) => index >= 0), `${order}`);
  assert.deepEqual(order, [...order].sort((a, b) => a - b));
  assert.equal(body.match(/quizmo-build:/g).length, 1);
  // What the app reads (core/models/app_release.dart).
  assert.equal(/quizmo-build:\s*(\d+)/.exec(body)[1], '143');
  assert.doesNotMatch(body, /Vorabversion|Preliminary/);
});

test('beta text marks a draft as preliminary in both languages', () => {
  const drafts = files({
    '1.9.0.md': note({ approved: false }),
    '1.9.0.en.md': note({ approved: false, body: '## New\n- Something new' }),
  });
  const body = releaseBody({ ...release, channel: 'beta', beta: true, read: drafts });
  assert.match(body, /<!-- quizmo-notes:de -->\n> \*\*Vorabversion der Patchnotes:\*\*[^\n]*\n\n## Neu/);
  assert.match(body, /<!-- quizmo-notes:en -->\n> \*\*Preliminary patch notes:\*\*[^\n]*\n\n## New/);
  assert.match(body, /also available with tag beta\)/);
  assert.match(body, /<!-- quizmo-build: 143 -->\n$/);
});

test('beta text without files has a short hint, downloads and the marker', () => {
  const body = releaseBody({ ...release, beta: true, read: files({}) });
  assert.match(body, /^Für diese Vorabversion gibt es noch keine Patchnotes\./);
  assert.match(body, /There are no patch notes for this preview version yet\./);
  assert.doesNotMatch(body, /quizmo-notes/);
  assert.match(body, /Downloads: Windows x64 Setup/);
  assert.match(body, /<!-- quizmo-build: 143 -->\n$/);
});

// The command line as the workflow calls it, in a folder of its own.
function run(command, entries, env) {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'quizmo-notes-'));
  try {
    fs.mkdirSync(path.join(directory, 'release-notes'));
    for (const [name, text] of Object.entries(entries)) {
      fs.writeFileSync(path.join(directory, 'release-notes', name), text);
    }
    return spawnSync(process.execPath, [path.join(__dirname, 'release_notes.cjs'), command], {
      cwd: directory, encoding: 'utf8', env: { PATH: process.env.PATH, ...env },
    });
  } finally {
    fs.rmSync(directory, { recursive: true, force: true });
  }
}

const cli = {
  NOTES_VERSION: '1.9.0', APP_BUILD: '143', CHANNEL: 'latest',
  CONTAINER_IMAGE: 'ghcr.io/o/quizmo-server:1.9.0',
};
const approvedOnDisk = { '1.9.0.md': note(), '1.9.0.en.md': note({ body: '## New\n- Something new' }) };

test('command line: a production release without approved notes exits with an error', () => {
  for (const command of ['check', 'body']) {
    for (const entries of [{}, { '1.9.0.md': note({ approved: false }), '1.9.0.en.md': note() }]) {
      const result = run(command, entries, { ...cli, BETA: 'false' });
      assert.equal(result.status, 1, command);
      assert.equal(result.stdout, '', command);
      assert.match(result.stderr, /^::error::Production release 1\.9\.0 stopped/);
    }
  }
});

test('command line: approved notes pass and print the release text', () => {
  assert.equal(run('check', approvedOnDisk, { ...cli, BETA: 'false' }).status, 0);
  const result = run('body', approvedOnDisk, { ...cli, BETA: 'false' });
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stdout, releaseBody({ ...release, beta: false, read: files(approvedOnDisk) }));
});

test('command line: beta passes without files; missing settings are an error', () => {
  const beta = run('check', {}, { ...cli, BETA: 'true' });
  assert.equal(beta.status, 0, beta.stderr);
  assert.match(beta.stdout, /::warning::release-notes\/1\.9\.0\.md is missing/);
  assert.equal(run('body', {}, { ...cli, BETA: 'true' }).status, 0);
  assert.equal(run('check', approvedOnDisk, { ...cli }).status, 1);
  assert.equal(run('check', approvedOnDisk, { ...cli, BETA: 'yes' }).status, 1);
  assert.equal(run('body', approvedOnDisk, { ...cli, BETA: 'false', APP_BUILD: '' }).status, 1);
  assert.equal(run('publish', approvedOnDisk, { ...cli, BETA: 'false' }).status, 1);
});

test('the workflow uses this script for the gate and the release text', () => {
  const workflow = fs.readFileSync(path.join(__dirname, '..', '.github', 'workflows', 'release.yml'), 'utf8');
  assert.match(workflow, /planReleaseNotes\(/);
  assert.match(workflow, /node tool\/release_notes\.cjs check/);
  assert.match(workflow, /node tool\/release_notes\.cjs body > /);
  assert.match(workflow, /--notes-file /);
  assert.match(workflow, /node --test tool\/release_policy\.test\.cjs tool\/release_notes\.test\.cjs/);
  // The technical commit list no longer replaces the notes for users.
  assert.doesNotMatch(workflow, /--generate-notes/);
  // The gate runs before anything is built or published.
  assert.ok(workflow.indexOf('planReleaseNotes(') < workflow.indexOf('\n  verify:'));
  const publish = workflow.slice(workflow.indexOf('\n  publish:'));
  assert.ok(publish.indexOf('release_notes.cjs check') < publish.indexOf('docker push'));
  assert.ok(publish.indexOf('release_notes.cjs body') < publish.indexOf('gh release create'));
});
