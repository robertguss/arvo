## Isolated SQLite rate-limit persistence bridge for `Arvo.Fixtures.McpDiscoveryApp`.
module Arvo.Fixtures.McpRlStore
expose init, check_specs
use Arvo.Sqlite.RateLimit

fn init(db: Sqlite.Database) : Result(Unit, Text)
  RateLimit.init_schema(db).map_error(fn(e) "#{e}" end)
end

fn check_specs(
  db: Sqlite.Database,
  clock: Clock,
  specs: List((Text, Int, Int, Text))
) : Result((Bool, Int, List((Text, Text))), Text)
  RateLimit.check_specs(db, clock, specs).map_error(fn(e) "#{e}" end)
end
