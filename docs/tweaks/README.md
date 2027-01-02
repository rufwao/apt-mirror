# DockFit / CCExit 開発引き継ぎ

最終更新: 2027-01-02。対象はオリジナルの二つのSpringBoard Tweak。既存のYouMod/EeveeSpotifyミラーは別プロジェクトとして扱う。

## まず読むもの

| ファイル | 役割 |
|---|---|
| [SPEC.md](SPEC.md) | 実装すべき挙動・UX・設定・非目標 |
| [STATUS.md](STATUS.md) | 現行バージョン・実機検証の履歴・既知の残課題 |
| [DECISIONS.md](DECISIONS.md) | なぜ現設計か、過去の失敗と代替案 |
| [BUILD.md](BUILD.md) | ビルド・確認・Sileo公開・復旧手順 |
| [AGENTS.md](../../AGENTS.md) | AI/開発者向けの作業ルール |

## 配置
- [tweak-poc/DockFit/Tweak.xm](../../tweak-poc/DockFit/Tweak.xm): ドック背景の自動調整。
- [tweak-poc/CCExit/Tweak.xm](../../tweak-poc/CCExit/Tweak.xm): CCの直接閉鎖とフェード。
- [CCExit設定](../../tweak-poc/CCExit/layout/Library/PreferenceLoader/Preferences/CCExit.plist): PreferenceLoader用の純粋なplist。
- [Logic.h](../../tweak-poc/Logic.h) / [test_logic.c](../../tweak-poc/tests/test_logic.c): UIKit非依存の幾何・判定、ホストテスト。
- [CI検証](../../tweak-poc/ci/verify.py), [ビルドworkflow](../../.github/workflows/tweak-poc.yml): 2個の独立DEBを生成・検査し、manifestと共に保存。
- [poc-debs/manifest.json](../../poc-debs/manifest.json): 公開対象となる二つの正確なビルド。
- [sync.py](../../sync.py), [同期workflow](../../.github/workflows/sync.yml): APTメタデータの生成・Pages配布。

Sileo source: https://rufwao.github.io/apt-mirror/ (表示名 00 My Repo)。
内部ディレクトリ名に歴史的な `poc` が残るが、製品名は DockFit / CCExit。既存パスを不用意に移動しない。ソースとドキュメントはGitで履歴を持たせ、Sileoの説明は機能・対応OSなど利用者向けの情報に限定する。

## 再開時
最新mainを取得し、STATUSの基準版と実際のmanifestを照合する。今回の依頼に必要な変更だけを行い、前回の良好な挙動を保つ。作業者のローカル環境や外部チャット履歴に依存しない。ユーザーの実機フィードバックは「実機確認」、ホスト/CIは「論理・コンパイル・配布検証」という別々の根拠として記録する。

次のAIに渡す最短指示: 「rufwao/apt-mirror の main を取得し、ルートの AGENTS.md と docs/tweaks の README・SPEC・STATUS・DECISIONS・BUILD を読んでから、指定された変更だけを実施して。現行DEBの挙動を維持し、独立したパッケージとしてビルド・検証して、必要な場合にSileoへ公開して。」
