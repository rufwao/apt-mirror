# PhotoShuffleFix 0.1.0 beta1
iOS 16 rootless / target iPhone13 iOS16.1. 独立した写真選択Tweak。初期状態は診断のみ、設定→PhotoShuffleFix→ランダム化ONで動作させる。現在は実機未確認、既存の壁紙や集中モードの設定ファイルを編集しない。

## 意図・仕様
- 純正の写真シャッフルの候補、変更頻度、個別画像レイアウト、時計、ウィジェット、Home Screenとのペア、集中モード連携を維持したまま、偏りを改善。固定壁紙・1枚の構成・プレビューやスナップショットは変更しない。
- iOS16.0ヘッダーで PhotosUIPrivate の PUWallpaperPosterController._nextPosterMedia / _updateCurrentPosterMedia、PFPosterConfiguration.media/identifier/shuffleConfiguration、PFPosterMedia.assetUUID/subpath を確認。iOS16.1では実機のクラス、selector、processを診断する。
- PhotosPosterProvider のみ注入対象。iOS17で確認されたbundle IDは com.apple.PhotosUIPrivate.PhotosPosterProvider。PhotosアプリやSpringBoardへは注入しない。実際のprocessが違えば読み込まれないので次回テストで調べる。
- nativeの返り値が同じ構成内の既存候補で、環境フラグ・署名等が確認できた場合だけ選択する。候補を作り直さない。smart shuffleの動的候補が配列外なら純正へ戻る。選択状態は同じイベントで再利用し、表示された候補のみ履歴に反映。未表示の候補からランダム、全候補を消費したら新しい周回、直前の写真を除外。
- 端末内に保持するのはSHA256化した候補/設定識別子、訪問履歴のみ。provider自身のhomeに Library/Application Support/PhotoShuffleFix/state.plist を作成。ログは /var/mobile/Library/Logs/PhotoShuffleFix.log（sandboxで不可ならprovider自身のhomeの Library/Application Support/PhotoShuffleFix/PhotoShuffleFix.log）。診断は候補数・候補の配列内序数・イベント番号・プロセス内の設定通し番号・頻度数値・動作モード・成否のみ。写真・実際の識別子をログに含めず、外部通信なし。永続化に失敗した場合はメモリ内のみで動作。
- 設定アプリのPreferenceLoaderによるplist、CFPreferences及びmobile prefsから読み取り。Providerのsandboxによって取得不能の可能性がある。既定はランダム化OFF（安全な診断）、診断ON。実機で反映されない場合は設定読込経路とsandboxを再調査。DND中の固定壁紙変更はしない。
- 未確認: iOS16.1 process/runtime、設定保存、native選択と表示の対応、複数rendererのevent counter、アプリ再起動を跨ぐ履歴、実際のHome Screenとの組み合わせ。例外・未知の型・pool外候補・previewならnativeを返す。

## 検証方法
1. SileoでPhotoShuffleFixを導入。ランダム化OFFのまま、純正の風景写真シャッフルを検証中だけ「タップ時」に変更し、5〜10回程度切り替える（実運用はHourlyに戻す）。DND固定壁紙と通常写真を往復する。設定変更・画像の破損がないことを確認。
2. FilzaでPhotoShuffleFix.logを検索。Extensionのhomeは端末ごとに異なるため固定UUIDを指定しない。ログの hooked / next eligible count / mode=observe を確認する。ログがなければprocess/filter検証が必要。
3. 設定→PhotoShuffleFix→ランダム化ON。次の切り替えから候補数とchosen/confirmed、および実際の画像が連続重複しないことを確認する。固定壁紙・プレビュー・壁紙編集・DND/解除時の動作を確認。問題があればOFFまたはパッケージ削除、必要な場合Respring。設定画面やhookが有効になっていない場合は再構築せず診断する。
4. ホスト純粋ロジックテスト: `cc -std=c11 -Wall -Wextra -Werror photo-shuffle/tests/test_shuffle.c -o /tmp/shuffle-test && /tmp/shuffle-test`。GitHub ActionsではTheos/macOS、arm64/arm64e、DEB metadata、Executable filter、PreferenceLoader plistまで検証。
5. 独立した shuffle-debs/manifest.json にソースcommitとSHAを保存し、Pagesのsyncへ接続。既存DockFit/CCExitのDEBおよび上流ミラーは独立。公開後、PackagesとダウンロードDEBのSHAを検証。

## 参照根拠
- https://github.com/donato-fiore/iOS-Runtime-Headers/blob/main/16.0/PrivateFrameworks/PhotosUIPrivate.framework/Headers/PUWallpaperPosterController.h
- https://github.com/donato-fiore/iOS-Runtime-Headers/blob/main/16.0/PrivateFrameworks/PhotosFormats.framework/Headers/PFPosterConfiguration.h
- https://github.com/qingralf/iOS16-Runtime-Headers/blob/main/protocols/PUWallpaperRenderingEnvironment.h
- https://pookjw.github.io/Develop/iOS_17_Poster_Live_Photo/article.html (iOS 17でのPhotosPosterProvider調査、16.1での確認とは別)
