# BEAST handoff for issue #101

Run [BEAST.ps1](BEAST.ps1) from the PR #119 branch in a local PowerShell 7
terminal with transcription off. Keep the live LAN cluster running in its
own checkout. The script locates that checkout through Docker. It uses a
disposable key and blocks it when the test ends or fails.

Choose a **new folder inside a private share or sync folder already accessible
to both machines**. Use the same physical folder on both machines even if
their local paths differ. The script creates the run folder. Pause other
gateway and Ollama requests during the test so the matching logs identify
each request. Both Windows clocks should be synchronized.

```powershell
git fetch origin
git switch slice/S14-gateway-lan-qualification
git pull --ff-only
$exchange = Read-Host 'Path on BEAST to the new shared run folder'
./setup-llm/ai-cluster/tests/lan-acceptance/BEAST.ps1 -ExchangeDirectory $exchange
```

Once the disposable key appears, open the [BSTYLE handoff](BSTYLE.md). Paste
the key directly into the secure prompt on BSTYLE. Leave the BEAST script
running. It matches the baseline, the authenticated WebUI chat, and the
retest to live gateway and native Ollama logs. It records the serving model
and device and verifies that the gateway start time stays the same during
revocation.

## Review and commit the BEAST report

Each runner writes its own JSON report to the shared folder and to the
repo. A failed run records the last stage reached and any observed
evidence. Review the report before committing. It contains timestamps
and request IDs, model and device evidence, and revocation results.
Credentials and raw logs stay local.

```powershell
$result = 'design/evidence/issue-101-beast.json'
Get-Content -LiteralPath $result
git add -- $result
git commit --only -m 'S14: Record BEAST acceptance evidence for #101' -- $result
git push
```

Push the BEAST report first. BSTYLE can then pull that commit before
committing its own report. If the run failed, keep the reports and use
a new shared run folder for the retry. If the console says it could not
block the disposable key, block the printed label from the owning
cluster checkout using its LAN operator.

When BSTYLE is ready to configure its ongoing client, issue its working key
from the live cluster checkout in a local terminal with transcription off.
Paste the displayed key into that client's credential prompt.

```powershell
./setup-llm/scripts/Invoke-AiClusterLan.ps1 -Action Issue -Label bstyle-client
```
