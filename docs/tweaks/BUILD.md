# ビルド・公開・回帰確認

## ビルド環境
Theos + Logos, Objective-C(++) ARC, SDKはCIのXcode iPhoneOS、deployment target iOS16.0、arm64/arm64e、`THEOS_PACKAGE_SCHEME=rootless`。ビルドは既存 [tweak-poc.yml](../../.github/workflows/tweak-poc.yml) の標準公開macOS Intel runner。MacPorts署名済みパッケージと固定Theos commitを使用。Intel Homebrew bottle取得の失敗とApple Silicon runner待ちがあったため、現行のMacPorts+Intelにしている。依存関係を無根拠に入れ替えない。

## 開発時
1. mainを最新にし、`poc-debs/manifest.json` と公開manifestを読み、現在配布している版を確認する。
2. 指定されたTweakのみを修正。変更対象の `control` のVersionを上げる（PoC時代の suffix は過去版のみ、現行名称はPoCなし）。依存やソース構成を変更した場合は検証も更新。
3. リポジトリrootからホスト論理テストを実行:

```sh
cc -std=c11 -Wall -Wextra -Werror tweak-poc/tests/test_logic.c -lm -o /tmp/tweak-logic-test
/tmp/tweak-logic-test
python3 -m py_compile tweak-poc/ci/verify.py sync.py
```

4. `tweak-poc/ci/verify.py` の版アサートを更新する（現状DockFit 0.1.0、CCExit 0.1.4の固定値）。今はDockFitに関して既存manifestのDEBをそのまま採用する特別処理がある。**将来DockFitを更新する場合はその分岐を意図的に改修し、新たにビルドしたDockFitを検証・採用すること。** CCExitのみの更新では既存DockFitハッシュとsource_commitを維持する。逆にDockだけの更新ならCCExitを維持する設計へ整理する。変更のないバイナリを同じversionで上書きしない。
5. macOSで個別に `gmake -C tweak-poc/DockFit package FINALPACKAGE=1` と `gmake -C tweak-poc/CCExit package FINALPACKAGE=1`。パッケージ出力先には古いビルドを混在させない。CIで `python3 tweak-poc/ci/verify.py` により名前・ID・版・architecture・実ファイル・filter・lipo・otool・設定plistを検証する（CIは `GITHUB_SHA` を用いる）。
6. 対象変更を1コミットでmainへ安全に反映する。GitHub Actionsが自動起動。途中で失敗ならログに基づき修正し、成功済みの配布を上書きしない。コミット前に関係ないファイル・私的情報が含まれていないことをdiffで確認する。

## 公開確認
Build workflowのstore jobが成功した2個のDEBと `poc-debs/manifest.json` をmainに保存する。sync workflowはbuild成功の完了通知を受けて `sync.py` でローカルmanifestとDEBの正確なpackage・version・SHA・architectureを確認し、APTのPackages/Packages.gz/Packages.bz2/Releaseおよび公開manifestを生成し、Pagesへdeployする。失敗時は既存公開版が残る。別に既存ミラーの6時間周期syncもある。ドキュメントのみの編集はビルド・syncのpush paths対象外。

- build/store/sync/deploy成功だけでなく、実際の https://rufwao.github.io/apt-mirror/manifest.json と /Packages を比較する。
- 期待するPackage、Version、Name、Filename、SHA256の整合性を確認。対象DEBを実ダウンロードし、sha256sum、dpkg-deb -f、dpkg-deb -c（必要に応じて -x）を実行。CCExit設定plistが `/var/jb/Library/PreferenceLoader/Preferences/CCExit.plist` に実際に存在することも確認。
- DockFitとCCExitのうち変更していない方のSHAが保持されていること、他のミラー対象の変化は予定されたupstream同期以外にないことを確認する。
- 公開完了を知らせる際は実機未検証項目を明記する。Sileoではソース更新→対象パッケージアップグレード→必要なRespring。設定変更自体はRespring不要の設計。

## 実機回帰テスト（CIとは別）
| 対象 | 確認事項 |
|---|---|
| DockFit | 通常4アイコン、Atriaで2段、色/ブラー、上下左右余白、Search pill/ページドット、アイコンタップ、ローテーション/画面遷移/Atria編集 |
| CCExit | depth0、明るさ/音量/通信、集中モード、音楽、Home通常/明るさ詳細、空白タップ、下端スワイプ、アクセサリ実操作 |
| CC設定 | 有効/無効、タップ・スワイプ個別、50/160/220/500ms、即時、再表示後の反映、複数回連続開閉、ログON/OFF |
| 共通 | 他アプリから・ロック画面からの開閉、SpringBoard安定性、Respring、セーフモード、アップグレード/削除後の復旧 |

実施した端末OS、導入版、実結果だけをSTATUSに記録し、未実施を成功扱いしない。受入済みのマイホーム残件を理由にリリースを勝手に戻さない。

## 復旧
問題のTweakだけをChoicy等でSpringBoard注入停止するか、Sileoから削除してRespring。SpringBoard起動不良ならDopamineのTweak Injection無効化状態から削除する。別のTweakやミラーの全削除は不要。以前の検証済みバイナリは `poc-debs/` に履歴として残る。必要に応じて対象版を個別ダウングレードし、復旧を確認する（公開manifestを無条件に巻き戻さない）。
