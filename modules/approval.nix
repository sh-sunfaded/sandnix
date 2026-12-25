# Human approval of destructive operations. Requests and decisions are files in
# the supervisor's session directory. The broker can write requests and only
# read decisions; the workload sees neither.
{
  config,
  lib,
  pkgs,
  ...
}:
{
  build = {
    # Arguments that connect the broker, and only the broker, to a directory
    # made by the supervisor.
    approvalArgs =
      source:
      lib.concatStringsSep " " [
        "--volume=${source}/requests:/run/approvals/requests"
        "--volume=${source}/decisions:/run/approvals/decisions:ro"
        "--env=SANDNIX_APPROVAL_DIR=/run/approvals"
      ];

    # The human runs this on the host, outside every container.
    approve = pkgs.writeShellApplication {
      name = "sandnix-approve";
      runtimeInputs = [
        pkgs.coreutils
        pkgs.jq
      ];
      text = ''
                usage="usage: sandnix-approve        list pending requests
                       sandnix-approve ID     show a request, then approve or deny it"
                if [ $# -gt 1 ]; then echo "$usage" >&2; exit 2; fi
                shopt -s nullglob

                # Only sessions of this user: anyone can create names in /tmp.
                requests=()
                for session in "''${XDG_RUNTIME_DIR:-/tmp}"/sandnix.*; do
                  if [ -O "$session" ] && [ ! -L "$session" ]; then
                    requests+=("$session"/approvals/requests/*.json)
                  fi
                done

                # The agent chooses the arguments. --ascii-output escapes control and
                # bidirectional characters, so they cannot disguise the request.
                show() { jq --ascii-output --monochrome-output "$@"; }

                if [ $# -eq 0 ]; then
                  for request in "''${requests[@]}"; do
        show --compact-output '[.id, .tool, .arguments, .expiresAt]' "$request" 2>/dev/null || true
                  done
                  exit 0
                fi

                id=$1
                [[ $id =~ ^[0-9a-f]{16}$ ]] || { echo "$usage" >&2; exit 2; }
                path=
                for request in "''${requests[@]}"; do
                  if [ "''${request##*/}" = "$id.json" ]; then path=$request; fi
                done
                if [ -z "$path" ]; then
                  echo "sandnix: no pending request $id" >&2
                  exit 1
                fi
                if [ ! -t 0 ]; then
                  echo "sandnix: a human must answer at a terminal" >&2
                  exit 1
                fi

                # Hash the copy that is shown, not a file that may change meanwhile.
                copy=$(mktemp)
                trap 'rm -f "$copy"' EXIT
                cat "$path" >"$copy"
                show . "$copy"
                read -r -p "Type 'approve' to run this once, 'deny' to refuse: " answer
                case $answer in
                  approve | deny) ;;
                  *) echo "Nothing decided. The request is still pending."; exit 1 ;;
                esac
                if [ ! -e "$path" ]; then
                  echo "sandnix: the request expired or was withdrawn" >&2
                  exit 1
                fi

                decisions=''${path%/requests/*}/decisions
                sha=$(sha256sum "$copy")
                umask 022 # readable by the broker's user; the session directory is private
                jq --null-input --arg sha "''${sha%% *}" --arg decision "$answer" --arg by "$(id -un)" \
                  '{requestSha256: $sha, decision: $decision, by: $by}' >"$decisions/$id.tmp"
                mv "$decisions/$id.tmp" "$decisions/$id.json"
                echo "Recorded: $answer"
      '';
    };
  };
}
