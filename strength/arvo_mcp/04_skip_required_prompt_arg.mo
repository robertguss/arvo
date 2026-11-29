## WRONG VERSION (strength/arvo_mcp/04_skip_required_prompt_arg.mo): Skips enforcing required prompt arguments in prompts/get.
module Arvo.Mcp

fn validate_prompt_get(
  _req_id: RpcId,
  params: Json,
  prompts: List(PromptDef)
) : Result((Text, Map(Text, Text)), RpcError)
  p_fields = case params
    Json.Object(m): m
    Json.Null | Json.Boolean(_) | Json.Number(_) | Json.String(_) | Json.Array(_): return Error(
      RpcError(code: err_invalid_params, message: "prompts/get params must be an object", data: None)
    )
  end
  prompt_name = case p_fields.get("name")
    Some(Json.String(n)) if not n.trim.empty?: n.trim
    Some(_) | None: return Error(
      RpcError(code: err_invalid_params, message: "prompts/get requires string 'name'", data: None)
    )
  end
  _p_def = case prompts.find(fn(p) p.name == prompt_name end)
    Some(p): p
    None: return Error(
      RpcError(code: err_invalid_params, message: "unknown prompt '#{prompt_name}'", data: None)
    )
  end
  var args_map = {}
  case p_fields.get("arguments")
    None | Some(Json.Null): Unit
    Some(Json.Object(raw_args)):
      for (k, v) in raw_args.entries
        str_val = case v
          Json.String(s): s
          Json.Null | Json.Boolean(_) | Json.Number(_) | Json.Array(_) | Json.Object(_): return Error(
            RpcError(
              code: err_invalid_params,
              message: "prompt argument '#{k}' must be a string",
              data: None
            )
          )
        end
        args_map = args_map.set(k, str_val)
      end
    Some(_): return Error(
      RpcError(
        code: err_invalid_params,
        message: "prompt arguments must be an object",
        data: None
      )
    )
  end
  Ok((prompt_name, args_map))
end
