// Patch notes for users in the release pipeline (#151).
//
// `release-notes/<version>.md` (German) and `<version>.en.md` (English) carry
// a small head (`version`, `approved`, optional `approvedBy`). A production
// release needs both files approved by a human and stops otherwise; a beta
// may publish a draft, labelled as preliminary, or a short hint without
// files. The app reads the same files with the same rules
// (`lib/core/models/release_notes.dart`); keep both in step.
//
//   node tool/release_notes.cjs check   # NOTES_VERSION, BETA
//   node tool/release_notes.cjs body    # + APP_BUILD, CONTAINER_IMAGE, CHANNEL
//
// `check` fails with a clear message when the release may not be published;
// `body` prints the release text: notes on top, then the download block and
// the `<!-- quizmo-build: N -->` marker the update check needs.

const fs = require('node:fs');
const path = require('node:path');

const folder = 'release-notes';
const headKeys = new Set(['version', 'approved', 'approvedBy']);
const reservedWords = ['quizmo-build', 'quizmo-notes'];

/** Reads one notes file; throws an Error that says what is wrong. */
function parseReleaseNote(source) {
  let text = String(source).replace(/\r\n?/g, '\n');
  if (text.startsWith('﻿')) text = text.slice(1);
  const lines = text.split('\n');
  if (lines[0].trimEnd() !== '---') {
    throw new Error('The file must start with a head between two "---" lines.');
  }
  const end = lines.findIndex((line, index) => index > 0 && line.trimEnd() === '---');
  if (end < 0) throw new Error('The head is not closed with "---".');
  const head = new Map();
  for (const line of lines.slice(1, end)) {
    if (line.trim() === '' || line.trimStart().startsWith('#')) continue;
    const match = /^([A-Za-z][A-Za-z0-9]*):(.*)$/.exec(line);
    if (!match) throw new Error(`Head line is not "key: value": "${line}".`);
    const key = match[1];
    if (!headKeys.has(key)) throw new Error(`Unknown head entry "${key}".`);
    if (head.has(key)) throw new Error(`Head entry "${key}" appears twice.`);
    head.set(key, match[2].trim());
  }
  const version = head.get('version');
  if (version === undefined) throw new Error('The head has no "version".');
  if (!/^\d+\.\d+\.\d+$/.test(version)) {
    throw new Error(`"version" must be MAJOR.MINOR.PATCH, not "${version}".`);
  }
  const approvedText = head.get('approved');
  if (approvedText === undefined) throw new Error('The head has no "approved".');
  if (approvedText !== 'true' && approvedText !== 'false') {
    throw new Error(`"approved" must be true or false, not "${approvedText}".`);
  }
  const body = lines.slice(end + 1).join('\n').trim();
  if (body === '') throw new Error('The notes are empty.');
  for (const word of reservedWords) {
    if (body.includes(word)) throw new Error(`The notes must not contain "${word}".`);
  }
  return {
    version,
    approved: approvedText === 'true',
    approvedBy: head.get('approvedBy') || null,
    body,
  };
}

/** Reads `release-notes/<name>` of the working directory, `null` if absent. */
function readFromDisk(name) {
  const file = path.join(folder, name);
  return fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;
}

/**
 * Decides what a release of `version` may publish.
 *
 * Returns `{ status, german, english, problems }` with status `approved`,
 * `draft` (beta only: both files valid, not both approved) or `missing`
 * (beta only: a file is absent or broken). Production throws unless both
 * languages are approved.
 */
function planReleaseNotes({ version, beta, read = readFromDisk }) {
  if (!/^\d+\.\d+\.\d+$/.test(String(version))) {
    throw new Error(`Expected MAJOR.MINOR.PATCH, not "${version}"`);
  }
  if (typeof beta !== 'boolean') throw new Error('beta must be true or false');
  const problems = [];
  const unapproved = [];
  const load = (name) => {
    const source = read(name);
    if (source === null || source === undefined) {
      problems.push(`${folder}/${name} is missing.`);
      return null;
    }
    let note;
    try {
      note = parseReleaseNote(source);
    } catch (error) {
      problems.push(`${folder}/${name} is not valid: ${error.message}`);
      return null;
    }
    if (note.version !== version) {
      problems.push(
        `${folder}/${name} states version ${note.version} in its head, not ${version}.`,
      );
      return null;
    }
    if (!note.approved) unapproved.push(`${folder}/${name} is a draft ("approved: false").`);
    return note;
  };
  const german = load(`${version}.md`);
  const english = load(`${version}.en.md`);
  const complete = german !== null && english !== null;
  if (complete && unapproved.length === 0) {
    return { status: 'approved', german, english, problems: [] };
  }
  const all = [...problems, ...unapproved];
  if (!beta) {
    throw new Error(
      `Production release ${version} stopped, nothing was published: ${all.join(' ')} ` +
      `A production release needs patch notes in German (${folder}/${version}.md) and ` +
      `English (${folder}/${version}.en.md), both reviewed by a human who sets ` +
      '"approved: true".',
    );
  }
  return complete
    ? { status: 'draft', german, english, problems: all }
    : { status: 'missing', german: null, english: null, problems: all };
}

/** The download block of every release; the update check reads its marker. */
function downloadBlock({ containerImage, channel, build }) {
  return 'Downloads: Windows x64 Setup, Windows portable ZIP, self-signed Android APK, ' +
    'Linux amd64 Docker image archive and Docker deployment ZIP. ' +
    `Container: ${containerImage} (also available with tag ${channel}). ` +
    'Verify downloads with SHA256SUMS.txt. The Windows installer is not code-signed; ' +
    'SmartScreen may warn. See the deployment ZIP README for Docker setup. ' +
    `<!-- quizmo-build: ${build} -->`;
}

/**
 * The release text: patch notes on top (German, English folded below it),
 * then the download block with the build marker. The notes sit between
 * `<!-- quizmo-notes:de -->` markers so the app can show them for an
 * available update.
 */
function releaseBody({ version, beta, build, containerImage, channel, read = readFromDisk }) {
  if (!/^[1-9]\d*$/.test(String(build))) throw new Error(`Invalid build number "${build}"`);
  if (!containerImage) throw new Error('Missing container image');
  if (!channel) throw new Error('Missing container channel');
  const plan = planReleaseNotes({ version, beta, read });
  const block = (language, note, hint) =>
    `<!-- quizmo-notes:${language} -->\n` +
    (plan.status === 'draft' ? `> ${hint}\n\n` : '') +
    `${note.body}\n` +
    `<!-- /quizmo-notes:${language} -->`;
  const notes = plan.status === 'missing'
    ? 'Für diese Vorabversion gibt es noch keine Patchnotes.\n\n' +
      'There are no patch notes for this preview version yet.'
    : `## Was ist neu in Quizmo ${version}\n\n` +
      block('de', plan.german,
        '**Vorabversion der Patchnotes:** noch nicht geprüft und bestätigt, kann sich bis zur fertigen Version ändern.') +
      '\n\n<details>\n<summary>English</summary>\n\n' +
      block('en', plan.english,
        '**Preliminary patch notes:** not reviewed and approved yet, may change until the final version.') +
      '\n\n</details>';
  return `${notes}\n\n---\n\n${downloadBlock({ containerImage, channel, build })}\n`;
}

function environment(name) {
  const value = process.env[name];
  if (value === undefined || value === '') throw new Error(`Missing environment variable ${name}`);
  return value;
}

function betaFromEnvironment() {
  const value = environment('BETA');
  if (value !== 'true' && value !== 'false') throw new Error('BETA must be true or false');
  return value === 'true';
}

function main(command) {
  const version = environment('NOTES_VERSION');
  const beta = betaFromEnvironment();
  if (command === 'check') {
    const plan = planReleaseNotes({ version, beta });
    for (const problem of plan.problems) console.log(`::warning::${problem}`);
    console.log(`Patch notes for ${version}: ${plan.status}`);
  } else if (command === 'body') {
    process.stdout.write(releaseBody({
      version,
      beta,
      build: environment('APP_BUILD'),
      containerImage: environment('CONTAINER_IMAGE'),
      channel: environment('CHANNEL'),
    }));
  } else {
    throw new Error('Usage: node tool/release_notes.cjs check|body');
  }
}

if (require.main === module) {
  try {
    main(process.argv[2]);
  } catch (error) {
    console.error(`::error::${error.message}`);
    process.exit(1);
  }
}

module.exports = { parseReleaseNote, planReleaseNotes, downloadBlock, releaseBody };
