;;; skk-dcomp-ext-test.el --- Tests -*- lexical-binding: t -*-

(require 'ert)
(require 'skk-dcomp-ext)

(defmacro skk-dcomp-ext-test--with-skk (&rest body)
  (declare (indent 0))
  `(let* ((dir (make-temp-file "dcomp" t))
          (skk-user-directory dir)
          (skk-kakutei-count 0)
          (skk-jisyo (expand-file-name "personal" dir))
          (skk-backup-jisyo (expand-file-name "backup" dir))
          (skk-record-file (expand-file-name "record" dir))
          (skk-init-file (expand-file-name "init" dir))
          (skk-large-jisyo nil)
          (skk-search-prog-list '((skk-search-jisyo-file skk-jisyo 0 t)))
          (skk-jisyo-code 'utf-8)
          (skk-show-annotation nil)
          (skk-show-inline nil)
          (skk-show-tooltip nil)
          (skk-egg-like-newline t)
          (dabbrev-check-other-buffers nil)
          (skk-dcomp-ext--history nil)
          (buffer (generate-new-buffer "*dcomp*")))
     (with-temp-file skk-jisyo
       (insert ";; okuri-ari entries.\n;; okuri-nasi entries.\n"
               "たんごへんかん /単語変換;note/単語返還/\n"
               "たんご /単語/\nてま /手間/\n"))
     (write-region "" nil skk-record-file)
     (unwind-protect
         (save-window-excursion
           (switch-to-buffer buffer)
           (skk-mode 1)
           (skk-dcomp-ext-mode 1)
           ,@body)
       (kill-buffer buffer)
       (when-let* ((buf (get-buffer " *personal*")))
         (with-current-buffer buf (set-buffer-modified-p nil))
         (kill-buffer buf))
       (delete-directory dir t))))

(ert-deftest skk-dcomp-ext-test-prefix ()
  (should (skk-dcomp-ext--eligible "め" "めりっと"))
  (should-not (skk-dcomp-ext--eligible "て" "てま"))
  (should-not (skk-dcomp-ext--eligible "き" "きゃくせきすう")))

(ert-deftest skk-dcomp-ext-test-menu ()
  (skk-dcomp-ext-test--with-skk
    (insert "メリットと単語変換。")
    (should (equal (skk-dcomp-ext--candidates "め" (point)) '(("めりっと" . "メリット"))))
    (execute-kbd-macro (kbd "T a"))
    (should (equal skk-dcomp-ext--menu '(("たんごへんかん" . "単語変換"))))
    (should skk-dcomp-multiple-overlays)
    (execute-kbd-macro (kbd "TAB s u"))
    (should (equal (buffer-string) "メリットと単語変換。単語変換す"))))

(ert-deftest skk-dcomp-ext-test-cycle ()
  (skk-dcomp-ext-test--with-skk
    (execute-kbd-macro (kbd "T a"))
    (should-not skk-dcomp-ext--menu)
    (execute-kbd-macro (kbd "n g o"))
    (should (equal (mapcar #'cdr skk-dcomp-ext--menu) '("単語変換" "単語返還")))
    (execute-kbd-macro (kbd "TAB TAB C-j"))
    (should (equal (buffer-string) "単語返還"))))

(ert-deftest skk-dcomp-ext-test-return-after-tab ()
  (skk-dcomp-ext-test--with-skk
    (execute-kbd-macro (kbd "T a n g o TAB RET"))
    (should (equal (buffer-string) "単語変換"))
    (should-not skk-henkan-mode)
    (should-not skk-dcomp-ext--menu)
    (should-not skk-dcomp-multiple-overlays)
    (should (equal skk-dcomp-ext--history '(("たんごへんかん" . "単語変換"))))
    (execute-kbd-macro (kbd "RET"))
    (should (equal (buffer-string) "単語変換\n"))))

(ert-deftest skk-dcomp-ext-test-return-event-after-tab ()
  (skk-dcomp-ext-test--with-skk
    ;; Bind <return> directly so Emacs does not translate it to RET.
    (local-set-key [return] #'newline-and-indent)
    (execute-kbd-macro (kbd "T a n g o TAB TAB <return>"))
    (should (equal (buffer-string) "単語返還"))
    (should-not skk-henkan-mode)))

(ert-deftest skk-dcomp-ext-test-return-after-tab-with-newline ()
  (skk-dcomp-ext-test--with-skk
    (let ((skk-egg-like-newline nil))
      (execute-kbd-macro (kbd "T a n g o TAB RET"))
      (should (equal (buffer-string) "単語変換\n"))
      (should-not skk-henkan-mode))))

(ert-deftest skk-dcomp-ext-test-spc ()
  (skk-dcomp-ext-test--with-skk
    (execute-kbd-macro (kbd "T a n g o SPC"))
    (should (eq skk-henkan-mode 'active))
    (skk-kakutei)
    (should (equal (buffer-string) "単語"))))


(ert-deftest skk-dcomp-ext-test-katakana ()
  (skk-dcomp-ext-test--with-skk
    (execute-kbd-macro (kbd "I n s u t o - r u q"))
    (should (equal (buffer-string) "インストール"))
    (should-not skk-dcomp-ext--history)
    (should (equal (skk-dcomp-ext--candidates "い" (point))
                   '(("いんすとーる" . "インストール"))))
    (erase-buffer)
    (should-not (skk-dcomp-ext--candidates "いん" (point)))))

(ert-deftest skk-dcomp-ext-test-space-after-tab ()
  (skk-dcomp-ext-test--with-skk
    (execute-kbd-macro (kbd "T a n g o TAB SPC"))
    (should (eq skk-henkan-mode 'active))
    (skk-kakutei)
    (should (equal (buffer-string) "単語"))))

(ert-deftest skk-dcomp-ext-test-restore ()
  (with-temp-buffer
    (setq-local skk-dcomp-activate t)
    (skk-dcomp-ext-mode 1)
    (skk-dcomp-ext-mode 1)
    (should-not skk-dcomp-activate)
    (skk-dcomp-ext-mode -1)
    (should skk-dcomp-activate)
    (should-not (local-variable-p 'skk-dcomp-multiple-activate))))

(ert-deftest skk-dcomp-ext-test-fallback ()
  (skk-dcomp-ext-test--with-skk
    (let ((skk-completion-prog-list '((skk-comp-from-jisyo skk-jisyo))))
      (execute-kbd-macro (kbd "T e TAB"))
      (should (equal (buffer-string) "▽てま")))))

(ert-deftest skk-dcomp-ext-test-local-order ()
  (skk-dcomp-ext-test--with-skk
    (insert "単語変換、単語返還。")
    (should (equal (mapcar #'cdr (skk-dcomp-ext--candidates "た" (point)))
                   '("単語返還" "単語変換")))
    (insert "単語変換")
    (should (equal (mapcar #'cdr (skk-dcomp-ext--candidates "た" (point)))
                   '("単語変換" "単語返還")))))

(ert-deftest skk-dcomp-ext-test-katakana-mode ()
  (skk-dcomp-ext-test--with-skk
    (execute-kbd-macro (kbd "q i n s u t o - r u q"))
    (should (equal (buffer-string) "インストール"))
    (should-not skk-dcomp-ext--history)
    (should (equal (skk-dcomp-ext--candidates "いん" (point))
                   '(("いんすとーる" . "インストール"))))))

(ert-deftest skk-dcomp-ext-test-katakana-both-directions ()
  (skk-dcomp-ext-test--with-skk
    (insert "インストールとインターネット。")
    (save-excursion (insert "インスタンスとインストール。"))
    (let ((dabbrev-check-other-buffers t)
          (dabbrev-select-buffers-function (lambda () (ert-fail "Unexpected fallback"))))
      (should (equal (mapcar #'cdr (skk-dcomp-ext--candidates "いん" (point)))
                     '("インターネット" "インストール" "インスタンス"))))
    (goto-char (point-min))
    (should (equal (cdar (skk-dcomp-ext--candidates "い" (point))) "インストール"))))

(ert-deftest skk-dcomp-ext-test-katakana-boundaries ()
  (skk-dcomp-ext-test--with-skk
    (insert "メインストリーム。インストール")
    (let ((skk-dcomp-ext-lookback 6))
      (should-not (skk-dcomp-ext--candidates "んす" (point))))
    (goto-char (point-min))
    (should (equal (mapcar #'cdr (skk-dcomp-ext--candidates "いん" (point)))
                   '("インストール")))
    (let ((skk-dcomp-ext-lookback 5))
      (should-not (skk-dcomp-ext--candidates "めい" (point))))))

(ert-deftest skk-dcomp-ext-test-katakana-other-buffer ()
  (skk-dcomp-ext-test--with-skk
    (let* ((source (generate-new-buffer "kata-source"))
           (dabbrev-check-other-buffers t)
           (dabbrev-search-these-buffers-only (list (buffer-name source)))
           (skk-dcomp-ext-history-size 0))
      (unwind-protect
          (progn
            (with-current-buffer source
              (insert "インストール")
              (goto-char 3))
            (execute-kbd-macro (kbd "I"))
            (should-not skk-dcomp-ext--menu)
            (execute-kbd-macro (kbd "n n"))
            (should (equal skk-dcomp-ext--menu '(("いんすとーる" . "インストール"))))
            (should (= (with-current-buffer source (point)) 3))
            (execute-kbd-macro (kbd "TAB C-j"))
            (should (equal (buffer-string) "インストール"))
            (should-not skk-dcomp-ext--history)
            (erase-buffer)
            (kill-buffer source)
            (should-not (skk-dcomp-ext--candidates "いん" (point))))
        (when (buffer-live-p source) (kill-buffer source))))))

(ert-deftest skk-dcomp-ext-test-dabbrev-settings ()
  (let* ((same (generate-new-buffer "kata-friend"))
         (other (generate-new-buffer "kata-other"))
         (dabbrev-check-other-buffers t)
         (dabbrev-check-all-buffers nil)
         (dabbrev-select-buffers-function (lambda () (list same other))))
    (unwind-protect
        (progn
          (with-current-buffer same (insert "インストール"))
          (with-current-buffer other (insert "インスタンス"))
          (should (equal (mapcar #'cdr (skk-dcomp-ext--remote-katakana "いん"))
                         '("インストール" "インスタンス")))
          (let ((skk-dcomp-ext-buffer-limit 1))
            (should (equal (skk-dcomp-ext--other-buffers) (list same))))
          (let ((dabbrev-ignored-buffer-regexps '("kata-friend")))
            (should (equal (skk-dcomp-ext--other-buffers) (list other))))
          (let ((dabbrev-check-other-buffers 'ask))
            (should-not (skk-dcomp-ext--other-buffers))))
      (kill-buffer same)
      (kill-buffer other))))

(ert-deftest skk-dcomp-ext-test-history-excludes-katakana ()
  (let ((skk-dcomp-ext--history nil))
    (skk-dcomp-ext--remember '("たんごへんかん" . "単語変換"))
    (skk-dcomp-ext--remember '("いんすとーる" . "インストール"))
    (should (equal skk-dcomp-ext--history '(("たんごへんかん" . "単語変換"))))
    (skk-dcomp-ext-clear-history)
    (should-not skk-dcomp-ext--history)))

;;; skk-dcomp-ext-test.el ends here
