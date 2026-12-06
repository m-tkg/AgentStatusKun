# AgentStatusKun

LLM Agent の残りリミットをメニューバーに表示する macOS 常駐アプリ（kun シリーズ）。

```
 ◎ ◎ ◎    上段: Claude / Codex / Muse
 ◎ ◎      下段: Antigravity（Gemini / Claude and GPT）
```

- 円グラフ（二重リング）: 外側 = 5h 残量（黒。ダークモードでは白）、内側 = 週残量（サービスの色）
- サービスの色: Claude = オレンジ / Codex = 水色 / Antigravity = 赤 / Muse = 青（要再認証・エラーは薄く表示）
- メニューにサービスごとの棒グラフ・残量・リセット時刻を表示
- メニューの「LLM agent 起動中はスリープしない」を ON にすると、エージェント（claude / codex / gemini / agy / opencode /
  cursor-agent の CLI と、Codex アプリ・Antigravity IDE）が起動している間はシステムをスリープさせない。ON の間はアイコン右下にコーヒーカップ（待機中は黒、エージェントが見つかって抑止中は赤）
  - 電源接続中は蓋を閉じてもスリープしない（`pmset disablesleep` を root で切り替える同梱ヘルパーを使う。
    初回だけシステム設定 → 一般 → ログイン項目と機能拡張 で AgentStatusKun のバックグラウンド実行を許可する）。
    バッテリー駆動中は蓋を閉じるとスリープする
- データは M5MyDashboard と同じ collector（`https://llmlimit.mtkg/api/device/llm`）から取得（既定 1 分毎）。
  表示するサービスは collector の Web UI（https://llmlimit.mtkg/settings）と、本アプリの設定「リミット」タブで選ぶ

## ビルド

```sh
swift test
LOCAL=1 bash Scripts/bundle.sh debug          # 署名証明書が無い環境は LOCAL=1 AD_HOC=1 ...
open "AgentStatusKun (Local).app"
```

共通方針（ローカライズ・アップデート・kuntraykun 連携・リリース手順）は [`CLAUDE_base.md`](./CLAUDE_base.md) を参照。
リリースは `Resources/Info.plist` のバージョンを上げる PR をマージしてから `make release-tag`。
