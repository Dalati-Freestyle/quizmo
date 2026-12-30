// Test runs of the pipeline (#197): the commit a beta is compared with, the
// older betas a new one stops, and the maintenance ticket of a failed daily run. Tested in ci_tests.test.cjs.
const marker = '<!-- quizmo-daily-tests -->';
const label = 'maintenance';

// The commit of the newest beta run whose tests passed, or '' (then the
// whole suite runs). A run counts by its verify job: a beta that had nothing
// to publish succeeds without testing anything, and one that failed later,
// while building, was tested all the same.
async function lastTestedBeta({ github, context, core }) {
  try {
    const { data } = await github.rest.actions.listWorkflowRuns({
      ...context.repo, workflow_id: 'beta.yml', branch: 'develop',
      event: 'push', per_page: 20,
    });
    for (const run of data.workflow_runs) {
      if (run.id === context.runId) continue;
      const { data: { jobs } } = await github.rest.actions.listJobsForWorkflowRun({
        ...context.repo, run_id: run.id, per_page: 50,
      });
      const tested = jobs.some((job) =>
        /(^|\/ )verify$/.test(job.name) && job.conclusion === 'success');
      if (tested) return run.head_sha;
    }
  } catch (error) {
    core.warning(`No beta to compare with: ${error.message}`);
  }
  return '';
}

// Stops the beta runs that are older than this one and returns their ids. A run
// whose publish job has started goes on: stopped halfway, it would leave no
// beta at all. Runs of other workflows (production) are never touched, and a
// problem here must not stop the new beta.
async function cancelOlderBetas({ github, context, core }) {
  const stopped = [];
  let runs = [];
  try {
    const { data } = await github.rest.actions.listWorkflowRuns({
      ...context.repo, workflow_id: 'beta.yml', branch: 'develop',
      event: 'push', per_page: 50,
    });
    runs = data.workflow_runs;
  } catch (error) {
    core.warning(`Older betas not found: ${error.message}`);
  }
  for (const run of runs) {
    if (run.status === 'completed' || run.run_number >= context.runNumber) continue;
    try {
      const { data: { jobs } } = await github.rest.actions.listJobsForWorkflowRun({
        ...context.repo, run_id: run.id, per_page: 50,
      });
      const publishing = jobs.some((job) =>
        /(^|\/ )publish$/.test(job.name) && job.status === 'in_progress');
      if (publishing) {
        core.info(`Run ${run.id} is publishing and goes on`);
        continue;
      }
      await github.rest.actions.cancelWorkflowRun({
        ...context.repo, run_id: run.id,
      });
      core.info(`Run ${run.id} (${run.head_sha}) is stopped`);
      stopped.push(run.id);
    } catch (error) {
      // It may have ended meanwhile.
      core.warning(`Run ${run.id} not stopped: ${error.message}`);
    }
  }
  return stopped;
}

// The failed tests of a `flutter test` log. On GitHub Actions each one is a
// group "❌ <file>: <name> (failed)"; elsewhere they are listed below
// "Failing tests:" at the end.
function failingTests(log) {
  const lines = log.split(/\r?\n/);
  const found = [];
  for (const line of lines) {
    const failed = /^(?:::group::)?❌ (.*?)(?: \(failed\))?$/u.exec(line);
    if (failed) found.push(failed[1]);
  }
  const start = lines.lastIndexOf('Failing tests:');
  if (start >= 0) {
    for (const line of lines.slice(start + 1)) {
      if (!line.startsWith('  ')) break;
      found.push(line.trim());
    }
  }
  return [...new Set(
    found.map((name) => name.replace(/^.*?\/(test\/)/, '$1')))];
}

function failureText({ context, sha, log }) {
  const { owner, repo } = context.repo;
  const url = `https://github.com/${owner}/${repo}`;
  const failed = failingTests(log);
  return [
    'Der tägliche Testlauf auf `develop` ist fehlgeschlagen.',
    '',
    `- Lauf: ${url}/actions/runs/${context.runId}`,
    sha ? `- Commit: ${url}/commit/${sha}` : '- Commit: unbekannt',
    '',
    ...(failed.length
      ? ['Fehlgeschlagene Tests:', '', '```text',
        ...failed.slice(0, 50).map((name) => name.replaceAll('```', "'''")),
        ...(failed.length > 50 ? [`… und ${failed.length - 50} weitere`] : []),
        '```']
      : ['Keine einzelnen Tests gefunden; die Ursache steht im Lauf (z. B. Analyse oder Einrichtung).']),
  ].join('\n');
}

// Opens the maintenance ticket, or comments on the one that is still open.
async function reportFailure({ github, context, sha = '', log = '' }) {
  const body = failureText({ context, sha, log });
  const open = await github.paginate(github.rest.issues.listForRepo, {
    ...context.repo, state: 'open', labels: label, per_page: 100,
  });
  const known = open.find((issue) =>
    !issue.pull_request && (issue.body ?? '').includes(marker));
  if (known) {
    await github.rest.issues.createComment({
      ...context.repo, issue_number: known.number, body,
    });
    return known.number;
  }
  try {
    await github.rest.issues.createLabel({
      ...context.repo, name: label, color: 'D4C5F9',
      description: 'Wartung, automatisch angelegt',
    });
  } catch (error) {
    if (error.status !== 422) throw error; // it exists already
  }
  const { data } = await github.rest.issues.create({
    ...context.repo, labels: [label],
    title: 'Maintenance: täglicher Testlauf auf develop fehlgeschlagen',
    body: `${marker}\n${body}`,
  });
  return data.number;
}

module.exports = {
  lastTestedBeta, cancelOlderBetas, failingTests, reportFailure, marker,
};
