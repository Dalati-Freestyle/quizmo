const assert = require('node:assert/strict');
const { test } = require('node:test');
const {
  lastTestedBeta, cancelOlderBetas, failingTests, reportFailure, marker,
} = require('./ci_tests.cjs');

const context = { repo: { owner: 'o', repo: 'r' }, runId: 9 };
const log = [
  '01:00 +5 -1: Some tests failed.', '', 'Failing tests:',
  '  /home/runner/work/r/r/test/a_test.dart: group name',
  '  /home/runner/work/r/r/test/b_test.dart: other', '', 'done',
].join('\n');

test('the base is the newest beta whose verify job passed', async () => {
  const jobs = {
    9: [{ name: 'release / verify', conclusion: 'success' }], // this run
    8: [{ name: 'release / verify', conclusion: 'failure' }],
    7: [{ name: 'release / verify', conclusion: 'skipped' }], // nothing to publish
    6: [{ name: 'release / verify', conclusion: 'success' },
      { name: 'release / android', conclusion: 'failure' }],
  };
  const github = { rest: { actions: {
    listWorkflowRuns: async () => ({ data: { workflow_runs:
      [9, 8, 7, 6].map((id) => ({ id, head_sha: `sha${id}` })) } }),
    listJobsForWorkflowRun: async ({ run_id }) => ({ data: { jobs: jobs[run_id] } }),
  } } };
  assert.equal(await lastTestedBeta({ github, context }), 'sha6');
});

test('without an answer from GitHub there is no base', async () => {
  const warnings = [];
  const github = { rest: { actions: {
    listWorkflowRuns: async () => { throw new Error('403'); },
  } } };
  const core = { warning: (text) => warnings.push(text) };
  assert.equal(await lastTestedBeta({ github, context, core }), '');
  assert.equal(warnings.length, 1);
});

test('a new beta stops the older ones, but none that is publishing', async () => {
  const run = (id, status) => ({ id, run_number: id, status, head_sha: `sha${id}` });
  const jobs = {
    4: [{ name: 'release / publish', status: 'in_progress' }],
    5: [{ name: 'release / android', status: 'in_progress' },
      { name: 'release / publish', status: 'queued' }],
    6: [{ name: 'release / verify', status: 'in_progress' }],
    7: [{ name: 'supersede', status: 'completed' }],
  };
  const stopped = [];
  const asked = [];
  const warnings = [];
  const github = { rest: { actions: {
    listWorkflowRuns: async (query) => {
      asked.push(query.workflow_id);
      return { data: { workflow_runs: [
        run(10, 'queued'), run(9, 'in_progress'), run(7, 'pending'),
        run(6, 'in_progress'), run(5, 'in_progress'), run(4, 'in_progress'),
        run(3, 'completed'),
      ] } };
    },
    listJobsForWorkflowRun: async ({ run_id }) => ({ data: { jobs: jobs[run_id] } }),
    cancelWorkflowRun: async ({ run_id }) => {
      if (run_id === 6) throw new Error('409'); // ended meanwhile
      stopped.push(run_id);
    },
  } } };
  const core = { info: () => {}, warning: (text) => warnings.push(text) };
  assert.deepEqual(
    await cancelOlderBetas({ github, context: { ...context, runNumber: 9 }, core }),
    [7, 5],
  );
  assert.deepEqual(stopped, [7, 5]);
  assert.deepEqual(asked, ['beta.yml']); // never a production release
  assert.equal(warnings.length, 1);
});

test('a new beta goes on when the older ones cannot be read', async () => {
  const warnings = [];
  const github = { rest: { actions: {
    listWorkflowRuns: async () => { throw new Error('403'); },
  } } };
  const core = { warning: (text) => warnings.push(text) };
  assert.deepEqual(await cancelOlderBetas({ github, context, core }), []);
  assert.equal(warnings.length, 1);
});

test('reads the failing tests from the end of the log', () => {
  assert.deepEqual(failingTests(log), [
    'test/a_test.dart: group name', 'test/b_test.dart: other',
  ]);
  assert.deepEqual(failingTests('All tests passed!'), []);
});

// Taken from the daily run 51946707305, whose ticket named no test.
test('reads the failing tests from the log of GitHub Actions', () => {
  const root = '/home/runner/work/quizmo/quizmo/test/presentation';
  assert.deepEqual(failingTests([
    `✅ ${root}/category_field_test.dart: a slide gets a category in its editor`,
    '::endgroup::',
    `::group::❌ ${root}/join_form_last_game_test.dart: stays usable and takes the game found in the LAN (failed)`,
    'The following TestFailure was thrown running a test:',
    "Expected: 'http://192.168.2.20:8080'",
    '::endgroup::', '',
    '::error::2270 tests passed, 1 failed, 2 skipped.',
  ].join('\n')), [
    'test/presentation/join_form_last_game_test.dart: stays usable and takes the game found in the LAN',
  ]);
});

function fakeGitHub(issues) {
  const calls = [];
  const record = (name, result) => async (args) => {
    calls.push([name, args]);
    return result;
  };
  return { calls, paginate: async () => issues, rest: { issues: {
    listForRepo: {},
    createComment: record('comment'),
    createLabel: async () => { throw Object.assign(new Error('exists'), { status: 422 }); },
    create: record('create', { data: { number: 5 } }),
  } } };
}

test('the first failure opens a ticket with run, commit and tests', async () => {
  const github = fakeGitHub([{ number: 1, body: 'another maintenance ticket' }]);
  assert.equal(await reportFailure({ github, context, sha: 'abc', log }), 5);
  const [[name, args]] = github.calls;
  assert.equal(name, 'create');
  assert.deepEqual(args.labels, ['maintenance']);
  for (const part of [marker, 'actions/runs/9', 'commit/abc', 'test/a_test.dart']) {
    assert.ok(args.body.includes(part), part);
  }
});

test('while the ticket is open, the next failure only comments', async () => {
  const github = fakeGitHub([{ number: 3, body: `${marker}\nold` }]);
  assert.equal(await reportFailure({ github, context }), 3);
  assert.deepEqual(github.calls.map(([name]) => name), ['comment']);
});
