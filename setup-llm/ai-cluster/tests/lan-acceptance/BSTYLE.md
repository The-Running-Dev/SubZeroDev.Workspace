# BSTYLE handoff for issue #101

Use the same PR #119 commit as BEAST. Open PowerShell 7 with transcription off.
Keep BSTYLE Ollama running on loopback with an empty running-model list. Start
here after the [BEAST runner](BEAST.md) displays the disposable key and the
new shared run folder is visible from BSTYLE. Keep both terminals open.

```powershell
git fetch origin
git switch slice/S14-gateway-lan-qualification
git pull --ff-only
$exchange = Read-Host 'Path on BSTYLE to the shared run folder created by BEAST'
./setup-llm/ai-cluster/tests/lan-acceptance/BSTYLE.ps1 -ExchangeDirectory $exchange -RemoveLaptopModel
```

Paste the disposable key into the secure prompt. Enter the existing Open
WebUI account when asked. The script records the network checks, scoped
authorization, coding answer, embedding size, signed-in WebUI request, and
revocation response. The two scripts exchange request evidence through the
shared folder and save it automatically.

With `-RemoveLaptopModel`, the script removes only `qwen2.5:7b` after
BEAST matches the baseline and WebUI requests. It checks the known digest
before removal, verifies the rest of the inventory, and repeats the coding
request. Omit the flag for a rehearsal that keeps the model. If the retest
fails after removal, the JSON still records the removal. Keep that report.

## Review and commit the BSTYLE report

After BEAST pushes its report, review the BSTYLE result and commit its file.
Both reports carry the same run ID. The BSTYLE report contains its LAN
source address, HTTP statuses, request IDs, timings, inventory counts,
and the observed revocation status. It excludes credentials and raw logs.

```powershell
$result = 'design/evidence/issue-101-bstyle.json'
Get-Content -LiteralPath $result
git pull --ff-only
git add -- $result
git commit --only -m 'S14: Record BSTYLE acceptance evidence for #101' -- $result
git push
```

Use a distinct scoped key for ongoing use. Issue it from the BEAST
operator console and store it in the chosen client's credential store.
Point the client at `http://192.168.1.50:4000/v1`, select `coding`, and
run one synthetic request through that client.
