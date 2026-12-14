#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift test
scripts/build.sh
app=build/Sidegleam.app
# Demo and synthetic fixtures must remain independent from private integrations.
python3 scripts/audit.py
plutil -extract NSRemindersFullAccessUsageDescription raw "$app/Contents/Info.plist" >/dev/null
"$app/Contents/MacOS/Sidegleam" --render-demo build/previews
for locale in en zh; do
  for width in 1100 1920; do
    pages=('' markets- pairs- index- groups- tiles- compact- focus- minutes- indicators- gold- portfolio- overview- news- earnings- alerts- replay-tail- company-replay-tail-)
    if [[ $width == 1100 ]]; then pages+=(earnings-peer-results- earnings-stopped- earnings-pick- earnings-pick-hourly- earnings-fetch-result- earnings-fetch-retry- earnings-blocked- earnings-no-benchmark- alert-unsettled- alert-prior- missing-prior- company-overnight- company-overnight-dates- company-replay- minutes-prior- year-entry-status- overnight-impact- extended-impact- company-coverage- excluded-holdings- import-codes- export-options- import-holdings- position-date- nav-entry- year-contributions- year-opening- indicator-minutes- indicator-year- indicator-format- alert-news- news-filtered- news-event-back- news-events- news-saved- news-changed- news-missing- news-days- news-actions- news-story-actions- news-citations- news-brief-search- news-brief-save- news-batch- news-article- news-overview- news-history- news-daily- news-ai-settings- news-consent- news-schedule- news-market- news-overnight- news-last-run- news-source-health- health-news-sources- market-rotation- market-overnight- market-overnight-replay- market-session- market-zones- minutes-lunch- minutes-review- minutes-indicator- daily-inspect- board-minutes- tile-minutes- board-attention- board-impact- research- health- health-checks- health-tasks- briefing- briefing-wait- briefing-overnight- briefing-coverage- briefing-listings- briefing-ai-settings- sources- import- import-defaults- import-watchlist- import-pin-existing- import-shared- yields- reminders- reminder-lists- reminder-connect- research-fetch- research-hourly- research-daily- research-paused- research-period- research-dates- research-company- research-excess- market-research- company-detail- company-research- company-stale- company-news- company-tracking- company-month- company-undated- company-release-review- company-earnings- company-share-class- research-stale- research-flags- research-items- research-revision- earnings-research- earnings-unmatched- earnings-week- earnings-cards- earnings-history- earnings-windows- earnings-conflicts- earnings-timing- earnings-local- earnings-quiet- earnings-recent- earnings-reaction- earnings-shanghai- earnings-tokyo- earnings-index- earnings-backfill- earnings-saved- earnings-batch- earnings-retry- earnings-tracking- earnings-restored- earnings-daily-price- earnings-daily-checked- earnings-peer-prices- earnings-close-check- earnings-close-batch- earnings-coverage- earnings-certainty- earnings-stale- earnings-months- earnings-call- earnings-link- earnings-origin- earnings-market- alert-gaps- alert-shanghai- alerts-tokyo- replay-shanghai- replay-tokyo- replay-hk- daily-shanghai- daily-tokyo- daily-hk- daily-tw- daily-kr- portfolio-overnight- portfolio-shanghai- close-pair-shanghai- year-shanghai- year-chart-shanghai- workspace-settings- health-calendar- health-ticks- health-schedule- health-overnight-due- health-retry-); fi
    for page in "${pages[@]}"; do
      test -s "build/previews/${page}$locale-$width.png"
    done
  done
done
