$ErrorActionPreference='Stop'
$dir=Join-Path $HOME '.pantrycents'
$day=([TimeZoneInfo]::ConvertTimeBySystemTimeZoneId([datetime]::UtcNow,'Eastern Standard Time')).ToString('yyyy-MM-dd')
$report=Get-Content "$dir/orlando-daily/$day.json" -Raw|ConvertFrom-Json
if($report.policy -ne 'scoped-files-only' -or $report.day -ne $day){throw 'Incorrect date'}
$batch=@(foreach($source in $report.report.psobject.Properties){
 foreach($row in $source.Value.rows){
  if($source.Name -notin @('publix-405','walmart-4588','walmart-4425','aldi-fl-32808-1768') -or $row.store_key -ne $source.Name){throw 'Out of scope'}
  $row
 }
})
if(!$batch.Count){Write-Output 'No scoped offers'}
$token=Get-Content "$dir/daily.credential"|ConvertTo-SecureString|ConvertFrom-SecureString -AsPlainText
$added=0
for($i=0;$i -lt $batch.Count;$i+=200){
 $chunk=@($batch[$i..([Math]::Min($batch.Count-1,$i+199))])
 $body=@{token=$token;d=$day;batch=$chunk}|ConvertTo-Json -Depth 5 -Compress
 $added+=Invoke-RestMethod -Uri 'https://lrrzzznsdgclfdmdrsxp.supabase.co/rest/v1/rpc/orlando_daily' -Method Post -Headers @{apikey=(Get-Content "$dir/daily.public")} -Body $body -ContentType 'application/json; charset=utf-8' -MaximumRedirection 0 -TimeoutSec 30
}
"Day $day submitted $($batch.Count) added $added"|Set-Content "$dir/orlando-daily/last-sync.txt"
