# 音ループ（OtoLoop）試作 v0.1

はやえもんのような、自分専用の音楽再生アプリ（iOSネイティブ / SwiftUI）。

## できること（試作v1）

- 完全オフライン：曲・ジャケット・設定・マーカーは全部iPhone内に保存。ログインなし、サーバーなし
- バックグラウンド再生＋ロック画面・イヤホンからの操作（再生/停止/曲送り/シーク）
- 速度変更 0.25〜2.00倍（音程はそのまま）
- ピッチ変更 ±12半音（速度とは独立）
- ABループ（区間は曲ごとに保存）
- 波形表示、タップ/ドラッグでシーク
- 5バンドEQ、シャッフル、リピート（なし/全曲/1曲）
- 曲ごとに速度・ピッチ・AB区間・再生位置を保存
- 取り込み：アプリ内の「＋」から複数選択、または他アプリの共有・「開く」から
  （対応形式はiOSが再生できるもの：MP3 / M4A / WAV / FLAC など）

## ビルド（無料ルート）

Macは不要。GitHub Actions の macOS ランナーでビルドする。

1. このフォルダをGitHubリポジトリに push する（mainブランチ）
2. Actions タブで「Build IPA (unsigned)」が自動で走る（手動実行も可）
3. 完了したら Artifacts から `OtoLoop-unsigned-ipa` をダウンロードし、中の `OtoLoop-unsigned.ipa` を取り出す

## iPhoneへのインストール（無料ルート）

未署名IPAを、自分のApple IDで署名して入れる。

- **SideStore**（おすすめ）：初回だけWindows PCでセットアップ。以後はiPhone単体で7日ごとの更新ができる
- **AltStore**：Windows PCに AltServer を入れ、同じWi-Fiで更新する

注意：無料Apple IDでは署名が7日で切れるため、切れる前に更新（Refresh）すること。
更新すれば曲や設定は消えない。アプリ自体を削除すると曲も消えるので注意。
同時に入れられるのは3アプリまで（SideStore/AltStore自体を含む）。

## 構成

- `OtoLoop/` … SwiftUIアプリ本体
  - `PlayerEngine.swift` … AVAudioEngine + AVAudioUnitTimePitch による再生エンジン
  - `Models.swift` … ライブラリ（端末内保存・取り込み）
  - `ContentView.swift` … 曲一覧・プレイヤー・EQ画面
- `project.yml` … XcodeGen 用プロジェクト定義
- `.github/workflows/build-ipa.yml` … クラウドMacで未署名IPAをビルド

## v0.2

- フォルダ階層（新規フォルダ作成、曲の移動）
- タグ付けとタグ検索・絞り込み
- フォルダごと取り込み（Googleドライブ等の階層をそのまま再現、重複は自動スキップ）
