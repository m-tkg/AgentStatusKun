# CLAUDE.md — AgentStatusKun

このリポジトリで作業する際のガイド。

**メニューバー常駐アプリ（kun シリーズ）共通の方針は、同梱の [`CLAUDE_base.md`](./CLAUDE_base.md) を参照**
（Swift Package 構成・日英ローカライズ・アップデート・kunkit 連携・リリース手順・ブランチ運用など）。
本ファイルには AgentStatusKun 固有の事項のみを記す。共通方針を変えるときは `CLAUDE_base.md` を編集する
（このリポジトリが共通ガイドの canonical。各 kun アプリはここから追従する）。

---

# AgentStatusKun 固有事項

## 概要
<!-- TODO: AgentStatusKun が何をするアプリかを1〜2行で書く。bundle ID は com.mtkg.agentstatuskun。 -->

## 機能
- **メニューバーアイコン**: サービスごとの円グラフ（二重リング）を 2 段のグリッドに並べた 1 枚の画像。
  外側リング = 5h 残量（黒。ダークのメニューバーでは見えないため `labelColor` で白）、内側リング = 週残量（サービス色）を
  12 時から時計回りに塗る（サービス色: Claude オレンジ / Codex 水色 / Antigravity 赤 / Muse 青。中心は空ける）。
  内側の下地はサービス色を薄くしたもので、週が 0% でも色で見分けられるようにしている。
  5h 枠の無いサービス（Muse）は 1 段ずらして外側 = 週、内側 = その他の枠（extra）（`IconGauge.ringValues`）。
  2 個以下は 1 段、3 個以上は 2 段で左上から右へ詰める。
  モデル別に枠が分かれるサービス（Antigravity）はモデルごとに 1 個ずつ、他のサービスの後ろ（＝下段）に置く
  （例: 上段 Claude / Codex / Muse、下段 Antigravity の Gemini / Claude and GPT）。並びは Core の `IconGauge.make`、
  グリッドとリング寸法は `GaugeGrid` / `GaugeRings`（テスト対象）。
  status が ok 以外（要再認証・エラー・取得待ち）はそのゲージだけ薄く描く。取得失敗が更新間隔の 3 倍続いたら全体を薄く表示。
  枠が無いリングは下地だけ。reset 時刻を過ぎた枠は次の取得を待たずに満タン扱い。
- **メニュー**: サービスごとに 1 項目のカスタムビュー（`LimitMenuRowView`）で、見出し（色の丸＋名前＋状態）の下に
  棒グラフ（アイコンと同じ配色: 5h 黒（ダークでは白） / 1w サービス色 / その他の枠 灰）・残量 %・リセット時刻（24h 以内 `16:30`、以降 `12/9 10:00`）を並べる。
  モデルグループが 2 つ以上あれば（Antigravity 等）サービス全体の 5h / 1w は出さず（グループのどれかと重複する）、グループ見出しと棒グラフだけを並べる。行の組み立ては Core の `LimitDetail`。
  クリックで Web UI を開く（ビュー付き項目は action が発火しないので `mouseUp` で処理）。
  kuntraykun のサブメニュー（v4）はビューを共有できないため、項目の title に 1 行の文字表記を入れてある。
  その下に最終更新・取得エラー・今すぐ更新・Web UI を開く。
- **スリープ抑止（メニューで切り替え）**: 「LLM agent 起動中はスリープしない」。ON の間は 10 秒毎に Mac 全体のプロセスを走査し、
  エージェントが 1 つでも起動していれば `ProcessInfo.beginActivity(.idleSystemSleepDisabled)` でシステムスリープを止める
  （画面のスリープは止めない）。mytty の「起動中」モード相当（「動作中」モードは無い）。
  ON のときはアイコンのグリッド右下（1 マス余分に取って必ず空ける）にコーヒーカップのマーク: 待機中（エージェント未起動）= 黒（ダークでは白）、エージェントが見つかって抑止中 = 赤。
  メニューにはチェックと「スリープ抑止中: Claude Code」などの状態行。設定ダイアログには出さない（ダイアログからの保存時は
  `sleep` を現在値で引き継ぎ、ダイアログ表示中にメニューで切り替えても巻き戻らないようにしている）。
  **蓋閉じ（clamshell sleep）**: アサーションでは止められないため、mytty と同じく同梱の特権ヘルパー
  `AgentStatusKunClamshellHelper`（SMAppService の LaunchDaemon、XPC）が root で `pmset disablesleep 1/0` を切り替える。
  有効にするのはエージェント起動中かつ電源接続中だけ（`LidClosedKeepAwake`。バッテリーでは発熱・電池切れを避けて使わない）。
  電源の変化は `PowerSourceMonitor`（IOPS 通知）で即反映。ヘルパーはアプリの PID を 2 秒毎に監視し、
  アプリが落ちたら元へ戻す（Core の `ClamshellHelperCore`）。初回はシステム設定「ログイン項目」で許可が要る:
  スリープ抑止 ON 時に登録し、未許可ならメニューの状態行（クリックで設定を開く）と ON 切り替え時のダイアログで案内する。
- **設定「リミット」タブ**: collector の API URL（確定時のみ反映）、更新間隔（30 秒 / 1 / 5 / 15 分）、表示するサービス。

## 技術メモ
- データ源は M5MyDashboard と同じ collector（`mtkg-org/miscpi-llmlimit-container`）の `GET https://llmlimit.mtkg/api/device/llm`。
  表示用に整形済み（表示するサービスの選択も collector の Web UI Settings 側）なので、アプリは描画だけを担う。
- モデル別の枠の表し方は collector の版で 2 通りある（1 サービス内の `groups` が複数 / 同名サービスが `model` 違いで複数）。
  どちらでも同じ表示になるよう、Core（`IconGauge.make` / `LimitDetail`）と メニュー見出し（モデル名を添える）で両対応している。
- HTTPS は MTKG Root CA。Mac ではシステムキーチェーンで信頼済みである前提で URLSession に任せる（証明書の同梱はしない）。
- アイコンは色付きのため template 画像にしない。下地の色は `NSImage(size:flipped:drawingHandler:)` で描画時の外観
  （ライト/ダーク）から解決する。配置計算は Core の `IconLayout`（テスト対象）、描画は `LimitIconRenderer`。
- アイコン・メニューは前回と内容が同じなら描き直さない（`StatusBarController` の `lastIconKey` / `lastMenuKey`）。
  変わったときだけ `KuntraykunIconExport.export` / `onMenuContentChanged` を呼ぶ。
- アイコン幅はゲージの個数で変わるため、更新バッジの横位置（`badgeLeading`）を描き直しのたびにアイコン幅へ合わせる。
- エージェントの判定は Core の `AgentProcessMatcher`。規則は mytty の `TerminalAgentProcessDetector.provider` に揃えている
  （実行ファイルのパス＋argv の先頭 2 つの basename / パスの一部。claude / codex / gemini / agy / opencode / cursor-agent）。
  加えてデスクトップアプリの Codex（`Codex.app`）と Antigravity IDE（`Antigravity.app`）も数える。判定は
  `<名前>.app/Contents/MacOS/` 直下のアプリ本体だけ（Helper・同梱ツールは重複するので数えない。開発機に未インストールのため
  標準の名前で判定しており、名前が違う版が出たら `AgentProcessMatcher.agentApps` に足す）。
  mytty は自分のターミナル内だけを見るが、こちらは Mac 全体を見るので誤検出の除外を足している:
  上記以外の `.app` 内のプロセス（デスクトップ版 Claude、Codex.app 同梱の codex など）と、常駐するだけの補助プロセス
  （`claude --chrome-native-host`（Chrome 拡張用に Chrome が常駐させる）、`codex app-server`（デスクトップ/IDE 用デーモン）、
  `mcp-server` / `mcp`）。実機でこれらが常時動いていて、除外しないと常にスリープしなくなることを確認済み。
- プロセス走査（`AgentProcessScanner`）は `proc_listallpids` / `proc_pidpath` / `KERN_PROCARGS2`。自分のユーザーのプロセスだけ見る。
  1 回 0.05 秒程度で、バックグラウンドで実行する。抑止の確認は `pmset -g assertions` に
  `PreventUserIdleSystemSleep named: "An LLM agent is running (AgentStatusKun)"` が出るかで見る。
- TCC 権限は不要（蓋閉じスリープ抑止のヘルパーだけ「ログイン項目」でのバックグラウンド実行の許可が要る）。
- 蓋閉じヘルパーの同梱は `bundle.sh`: `Contents/MacOS/AgentStatusKunClamshellHelper` と
  `Contents/Library/LaunchDaemons/<bundle ID>.clamshelld.plist`（ラベル＝ mach サービス名、`ClamshellHelperService`）。
  ヘルパーは識別子をラベルにして先に個別署名し、アプリ本体は `--deep` なしで署名する。ヘルパーは
  `com.mtkg.agentstatuskun(.local)` かつ OU `G72M73C546` で署名されたアプリからの XPC 接続だけ受け付けるため、
  アドホック署名では使えない（Developer ID の無い開発機では `TEAM_ID=<個人ID> SIGN_IDENTITY="Apple Development: …"` で
  署名すると OU が同じなので試せる）。確認は `pmset -g | grep SleepDisabled`。
  mytty も同じ `pmset disablesleep` を使うため、両方が有効のときに片方が解除すると、もう片方の分も解除される。
- kuntraykun に集約させるとアイコン（＝表示そのもの）が隠れるので、このアプリは集約対象から外して使うのが基本。

## Kuntraykun 連携（実装済み・kunkit 利用）
- `KuntraykunBridge`（kunkit の `KunIntegrationBridge`）を標準配線で使用。
  `StatusBarController.makeKuntraykunBridge()` → `AppDelegate` で `start()`。
- v2: アイコンは `KuntraykunIconExport.export(_:)` で書き出し済み（アイコンを差し替える箇所を
  追加したら、その全てで export し直すこと）。
- v3: 更新有無は `kuntraykunBridge?.reportUpdate(_:)` で通知済み。
- v4: メニュー文言の変化は `onMenuContentChanged` → `exportMenuSnapshot()` で再書き出し済み
  （メニュー項目を動的に変える機能を足したら、同じ配線に乗せる）。
