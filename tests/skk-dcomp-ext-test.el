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
    (should (equal (skk-dcomp-ext--candidates "いん" (point-min))
                   '(("いんすとーる" . "インストール"))))
    (should-not (skk-dcomp-ext--candidates "い" (point-min)))
    (skk-dcomp-ext-clear-history)
    (should-not (skk-dcomp-ext--candidates "いん" (point-min)))))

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
    (should (equal (skk-dcomp-ext--candidates "いん" (point-min))
                   '(("いんすとーる" . "インストール"))))))

;;; skk-dcomp-ext-test.el ends here
