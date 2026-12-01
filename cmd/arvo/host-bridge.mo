## Replays `mo` runs the launcher made on the host. A `mo` started from inside `mo run` is
## confined to the app folder and cannot read dependencies outside it, so `bin/arvo` runs those
## first and passes each as `ARVO_HOST_REPLY_<n>_{ARGS,STATUS,STDOUT}` with `ARVO_HOST_REPLY_COUNT`.
module HostBridge
expose mo_run
use Command

## The launcher's output for `mo ARGS` when it ran exactly that, otherwise a run through `cmd`.
fn mo_run(env: Env, cmd: Command, args: List(Text), within: Duration) : Result(
  Command.Output,
  Command.CommandError
)
  count = (env.get("ARVO_HOST_REPLY_COUNT") or "").to_int or 0
  var i = 0
  while i < count
    if (env.get("ARVO_HOST_REPLY_#{i}_ARGS") or "").lines == args
      status = (env.get("ARVO_HOST_REPLY_#{i}_STATUS") or "").to_int or 1
      return Ok(Command.output(status, env.get("ARVO_HOST_REPLY_#{i}_STDOUT") or "", ""))
    end
    i += 1
  end
  cmd.run("mo", args, within)
end

test "mo_run replays the launcher's run of the same arguments and otherwise runs the command"
  env = Env.of({
    "ARVO_HOST_REPLY_COUNT": "2",
    "ARVO_HOST_REPLY_0_ARGS": "test\n--jobs\n4\n--json\n--mutants\nmain.mo",
    "ARVO_HOST_REPLY_0_STATUS": "1",
    "ARVO_HOST_REPLY_0_STDOUT": "{\"event\":\"mutant_summary\",\"tried\":4,\"killed\":3}",
    "ARVO_HOST_REPLY_1_ARGS": "test\n--json\ntests/evals/corpus-eval.mo",
    "ARVO_HOST_REPLY_1_STATUS": "0",
    "ARVO_HOST_REPLY_1_STDOUT": "{\"record\":\"totals\",\"passed\":12}"
  })
  direct = Command.fake(
    Command.replies([(Command.spec("mo", ["check", "main.mo"]), Command.ok_output("checked"))])
  )
  assert mo_run(env, direct, ["test", "--jobs", "4", "--json", "--mutants", "main.mo"], 1.seconds) is
    Ok(mutants)
  assert mutants.status == 1 and mutants.stdout.contains?("\"killed\":3")
  assert mo_run(env, direct, ["test", "--json", "tests/evals/corpus-eval.mo"], 1.seconds) is Ok(evals)
  assert evals.status == 0 and evals.stdout.contains?("\"passed\":12")
  assert mo_run(env, direct, ["check", "main.mo"], 1.seconds) is Ok(checked)
  assert checked.stdout == "checked"
  assert mo_run(env, direct, ["test", "--json", "other.mo"], 1.seconds) is Error(_)
  assert mo_run(Env.of({}), direct, ["check", "main.mo"], 1.seconds) is Ok(unbridged)
  assert unbridged.stdout == "checked"
end
