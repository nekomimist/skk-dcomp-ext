;;; skk-dcomp-ext.el --- Early completion of long words in DDSKK -*- lexical-binding: t -*-

;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1") (ddskk "17.1"))
;; Keywords: i18n, input method, japanese
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; Early completion of long words in DDSKK.
;; Predicts final spellings from 1-3 kana of an okuri-nashi reading using
;; the current buffer, open buffers (for katakana), and the personal dictionary.
;;
;; Enable with (add-hook 'skk-mode-hook #'skk-dcomp-ext-mode).
;; Press TAB to cycle candidates, continue typing or press C-j to commit,
;; or press SPC to convert the original reading.
;; RET commits and adds a newline only when `skk-egg-like-newline' is nil.

;;; Code:

(require 'cl-lib)
(require 'dabbrev)
(require 'seq)
(require 'skk-dcomp)

(defgroup skk-dcomp-ext nil
  "Long word completion in DDSKK."
  :group 'skk-dcomp)

(defcustom skk-dcomp-ext-min-keys 5
  "Minimum estimated number of remaining romaji keys."
  :type 'positive-integer)

(defcustom skk-dcomp-ext-limit 3
  "Maximum number of candidates to display."
  :type 'positive-integer)

(defcustom skk-dcomp-ext-lookback 10000
  "Maximum characters to search in each direction per buffer."
  :type 'positive-integer)

(defcustom skk-dcomp-ext-buffer-limit 12
  "Maximum other buffers to scan for katakana after two or more kana.
Set to zero to restrict katakana search to the current buffer."
  :type 'natnum)

(defcustom skk-dcomp-ext-history-size 200
  "Number of recent dictionary spellings shared across buffers in memory.
Set to zero to disable sharing."
  :type 'natnum)

(defvar skk-dcomp-ext--history nil)
(defvar-local skk-dcomp-ext--saved nil)
(defvar-local skk-dcomp-ext--menu nil)
(defvar-local skk-dcomp-ext--key nil)
(defvar-local skk-dcomp-ext--index -1)
(defvar-local skk-dcomp-ext--last-confirmation nil)

(defun skk-dcomp-ext--keys (kana)
  "Estimate romaji keystrokes for KANA."
  (cl-loop for c across kana sum
           (if (memq c '(?あ ?い ?う ?え ?お ?ん ?っ ?ー ?ゃ ?ゅ ?ょ)) 1 2)))

(defun skk-dcomp-ext--eligible (prefix kana)
  "Return non-nil if KANA is worth completing from PREFIX."
  (and (string-prefix-p prefix kana)
       (< (length prefix) (length kana))
       (not (string-suffix-p "っ" prefix))
       (let ((tail (substring kana (length prefix))))
         (and (not (string-match-p "\\`[ゃゅょぁぃぅぇぉ]" tail))
              (>= (skk-dcomp-ext--keys tail) skk-dcomp-ext-min-keys)))))

(defun skk-dcomp-ext--dictionary (prefix)
  "Read matching spelling pairs for PREFIX from the live personal dictionary."
  (when-let* ((buf (skk-get-jisyo-buffer skk-jisyo 'nomsg)))
    (with-current-buffer buf
      (save-excursion
        (goto-char (point-min))
        (let ((pattern (concat "^\\(" (regexp-quote prefix) "[ぁ-ゖー]*\\) /\\(.+\\)/$"))
              result)
          (while (re-search-forward pattern nil t)
            (let ((kana (match-string-no-properties 1))
                  (forms (match-string-no-properties 2)))
              (when (skk-dcomp-ext--eligible prefix kana)
                (dolist (form (split-string forms "/" t))
                  (let ((text (car (split-string form ";"))))
                    (unless (or (equal text kana)
                                (string-match-p "\\`[ (]\\|[#[:cntrl:]]\\|\\`\\'" text))
                      (push (cons kana text) result)))))))
          (nreverse result))))))

(defun skk-dcomp-ext--remember (pair)
  "Move PAIR to the front of the in-memory history."
  (when (and (> skk-dcomp-ext-history-size 0)
             (not (string-match-p "\\`[ァ-ヺー]+\\'" (cdr pair))))
    (setq skk-dcomp-ext--history
          (seq-take (cons pair (delete pair skk-dcomp-ext--history))
                    skk-dcomp-ext-history-size))))

;;;###autoload
(defun skk-dcomp-ext-clear-history ()
  "Forget all shared completion history."
  (interactive)
  (setq skk-dcomp-ext--history nil))

(defun skk-dcomp-ext--katakana (prefix start end)
  "Find whole katakana runs matching PREFIX between START and END.
Return (POSITION READING . TEXT) entries, latest first."
  (save-excursion
    (goto-char start)
    (let ((needle (skk-hiragana-to-katakana prefix))
          (case-fold-search nil)
          hits)
      (while (search-forward needle end t)
        (let ((pos (- (point) (length needle))))
          (skip-chars-forward "ァ-ヺー" end)
          ;; Neither the prefix nor the scan boundary may split a run.
          (unless (or (and (> pos (point-min))
                           (save-excursion (goto-char (1- pos)) (looking-at-p "[ァ-ヺー]")))
                      (looking-at-p "[ァ-ヺー]"))
            (let* ((text (buffer-substring-no-properties pos (point)))
                   (kana (skk-katakana-to-hiragana text)))
              (when (skk-dcomp-ext--eligible prefix kana)
                (push (cons pos (cons kana text)) hits))))))
      hits)))

(defun skk-dcomp-ext--other-buffers ()
  "Select buffers in dabbrev order without asking during input."
  (when (and (> skk-dcomp-ext-buffer-limit 0)
             (eq dabbrev-check-other-buffers t))
    (let ((sources (or dabbrev-search-these-buffers-only
                       (append (funcall dabbrev-select-buffers-function)
                               (and dabbrev-check-all-buffers (buffer-list)))))
          result)
      (while (and sources (< (length result) skk-dcomp-ext-buffer-limit))
        (let* ((source (pop sources))
               (buf (and source (get-buffer source)))
               (name (and buf (buffer-name buf))))
          (when (and name (not (eq buf (current-buffer)))
                     (not (memq buf result)) (not (minibufferp buf))
                     (not (string-prefix-p " " name))
                     (not (member name dabbrev-ignored-buffer-names))
                     (not (seq-some (lambda (re) (string-match-p re name))
                                    dabbrev-ignored-buffer-regexps))
                     (not (and (boundp 'dabbrev-ignored-buffer-modes)
                               (apply #'provided-mode-derived-p
                                      (buffer-local-value 'major-mode buf)
                                      dabbrev-ignored-buffer-modes))))
            (push buf result))))
      (nreverse result))))

(defun skk-dcomp-ext--remote-katakana (prefix)
  "Collect matching katakana for PREFIX from other buffers."
  (let ((radius skk-dcomp-ext-lookback)
        (limit skk-dcomp-ext-limit)
        (buffers (skk-dcomp-ext--other-buffers))
        result)
    (while (and buffers (< (length result) limit))
      (let ((buf (pop buffers)))
        (when (buffer-live-p buf)
          (with-current-buffer buf
            (let* ((origin (point))
                   (hits (skk-dcomp-ext--katakana
                          prefix (max (point-min) (- origin radius))
                          (min (point-max) (+ origin radius)))))
              (setq hits (sort hits (lambda (a b)
                                      (< (abs (- (car a) origin))
                                         (abs (- (car b) origin))))))
              (while (and hits (< (length result) limit))
                (let ((pair (cdr (pop hits))))
                  (cl-pushnew pair result :test #'equal))))))))
    (nreverse result)))

(defun skk-dcomp-ext--candidates (prefix end)
  "Find spellings for PREFIX before END, after point and in other buffers."
  (save-match-data
    (save-excursion
      (let* ((start (max (point-min) (- end skk-dcomp-ext-lookback)))
             (dict (skk-dcomp-ext--dictionary prefix))
             (before (skk-dcomp-ext--katakana prefix start end))
             (after (skk-dcomp-ext--katakana
                     prefix (point) (min (point-max) (+ (point) skk-dcomp-ext-lookback))))
             (extended (> (length prefix) 1))
             (history (and extended (> skk-dcomp-ext-history-size 0)
                           (seq-filter (lambda (pair) (member pair dict))
                                       skk-dcomp-ext--history)))
             (fallback (and extended (not before) (not after)
                            (skk-dcomp-ext--remote-katakana prefix))))
        (dolist (pair dict)
          (goto-char end)
          (when (search-backward (cdr pair) start t)
            (push (cons (point) pair) before)))
        (let ((pairs (append (mapcar #'cdr (sort before (lambda (a b) (> (car a) (car b)))))
                             (mapcar #'cdr (nreverse after))
                             history fallback (and extended dict)))
              seen result)
          (while (and pairs (< (length result) skk-dcomp-ext-limit))
            (let ((pair (pop pairs)))
              (unless (member (cdr pair) seen)
                (push (cdr pair) seen)
                (push pair result))))
          (nreverse result))))))

(defun skk-dcomp-ext--reading ()
  "Return the plain kana reading currently being entered, if any."
  (when (and skk-mode skk-j-mode (eq skk-henkan-mode 'on)
             (not (or skk-abbrev-mode skk-okurigana skk-hint-inhibit-dcomp
                      skk-katakana (minibufferp)))
             (equal skk-prefix "")
             (markerp skk-henkan-start-point)
             (eq (marker-buffer skk-henkan-start-point) (current-buffer))
             (<= 1 (- (point) skk-henkan-start-point) 3))
    (let ((key (buffer-substring-no-properties skk-henkan-start-point (point))))
      (when (string-match-p "\\`[ぁ-ゖー]+\\'" key) key))))

(defun skk-dcomp-ext--hide ()
  "Remove the current menu."
  (skk-delete-overlay skk-dcomp-multiple-overlays)
  (setq skk-dcomp-ext--menu nil skk-dcomp-ext--key nil skk-dcomp-ext--index -1))

(defun skk-dcomp-ext--show ()
  "Display the current menu using DDSKK overlays."
  (let ((skk-dcomp-multiple-rows skk-dcomp-ext-limit)
        (skk-dcomp-multiple-key "")
        (skk-dcomp-multiple-select-index skk-dcomp-ext--index))
    (skk-dcomp-multiple-show (mapcar #'cdr skk-dcomp-ext--menu))))

(defun skk-dcomp-ext--track ()
  "Record completed input without collecting text during cursor motion."
  (when (and skk-mode (not (minibufferp)) (> skk-dcomp-ext-history-size 0))
    (let ((entry (car skk-kakutei-history)))
      (when (and entry (not (eq entry skk-dcomp-ext--last-confirmation))
                 (eq (nth 2 entry) (current-buffer))
                 (stringp (car entry)) (stringp (cadr entry)))
        (setq skk-dcomp-ext--last-confirmation entry)
        (skk-dcomp-ext--remember
         (cons (car entry) (car (split-string (cadr entry) ";"))))))))

(defun skk-dcomp-ext--refresh ()
  "Refresh predictions after an input command."
  (unless (eq this-command 'skk-dcomp-ext-next)
    (skk-dcomp-ext--hide)
    (save-match-data (skk-dcomp-ext--track))
    (when-let* ((key (skk-dcomp-ext--reading))
                ((not (eq this-command 'skk-comp-do)))
                ((< (1+ skk-dcomp-ext-limit) (window-body-height)))
                (pairs (skk-dcomp-ext--candidates key skk-henkan-start-point)))
      (setq skk-dcomp-ext--menu pairs skk-dcomp-ext--key key)
      (skk-dcomp-ext--show))))

(defun skk-dcomp-ext--replace (text)
  "Replace the current reading with TEXT."
  (delete-region skk-henkan-start-point (point))
  (insert text))

(defun skk-dcomp-ext--valid-p ()
  "Return non-nil if the menu still describes the active reading."
  (and skk-dcomp-ext--menu skk-mode (eq skk-henkan-mode 'on)
       (markerp skk-henkan-start-point)
       (eq (marker-buffer skk-henkan-start-point) (current-buffer))
       (<= (point-min) skk-henkan-start-point (point))
       (equal (buffer-substring-no-properties skk-henkan-start-point (point))
              (if (< skk-dcomp-ext--index 0) skk-dcomp-ext--key
                (cdr (nth skk-dcomp-ext--index skk-dcomp-ext--menu))))))

(defun skk-dcomp-ext-next ()
  "Select the next visible spelling, cycling back to the reading."
  (interactive "*")
  (when (skk-dcomp-ext--valid-p)
    (setq skk-dcomp-ext--index
          (if (< (1+ skk-dcomp-ext--index) (length skk-dcomp-ext--menu))
              (1+ skk-dcomp-ext--index) -1))
    (skk-dcomp-ext--replace
     (if (< skk-dcomp-ext--index 0) skk-dcomp-ext--key
       (cdr (nth skk-dcomp-ext--index skk-dcomp-ext--menu))))
    (skk-dcomp-ext--show)))

(defun skk-dcomp-ext--before ()
  "Finish a selection before the next command."
  (when (and skk-dcomp-ext--menu (not (eq this-command 'skk-dcomp-ext-next)))
    (when (and (>= skk-dcomp-ext--index 0) (skk-dcomp-ext--valid-p))
      (let ((pair (nth skk-dcomp-ext--index skk-dcomp-ext--menu)))
        (if (or (eq this-command 'keyboard-quit) (eq last-command-event skk-start-henkan-char))
            (skk-dcomp-ext--replace skk-dcomp-ext--key)
          ;; Leave `skk-henkan-mode' intact for DDSKK's newline check.
          (unless (memq last-command-event '(?\r return))
            (skk-kakutei))
          (skk-dcomp-ext--remember pair))))
    (skk-dcomp-ext--hide)))

(defvar skk-dcomp-ext-mode-map
  (let ((map (make-sparse-keymap)))
    (dolist (key '("\t" [tab]))
      (define-key map key
                  '(menu-item "" skk-dcomp-ext-next :filter
                              (lambda (command) (and (skk-dcomp-ext--valid-p) command)))))
    map))

;;;###autoload
(define-minor-mode skk-dcomp-ext-mode
  "Predict long spellings while entering a DDSKK reading in this buffer."
  :lighter " D+"
  (cond
   (skk-dcomp-ext-mode
    (unless skk-dcomp-ext--saved
      (setq skk-dcomp-ext--last-confirmation (car skk-kakutei-history))
      (dolist (var '(skk-dcomp-activate skk-dcomp-multiple-activate))
        (push (list var (local-variable-p var) (symbol-value var)) skk-dcomp-ext--saved)
        (set (make-local-variable var) nil)))
    (add-hook 'pre-command-hook #'skk-dcomp-ext--before nil t)
    (add-hook 'post-command-hook #'skk-dcomp-ext--refresh nil t))
   (t
    (remove-hook 'pre-command-hook #'skk-dcomp-ext--before t)
    (remove-hook 'post-command-hook #'skk-dcomp-ext--refresh t)
    (skk-dcomp-ext--hide)
    (dolist (entry skk-dcomp-ext--saved)
      (if (cadr entry) (set (car entry) (nth 2 entry))
        (kill-local-variable (car entry))))
    (setq skk-dcomp-ext--saved nil skk-dcomp-ext--last-confirmation nil))))

(provide 'skk-dcomp-ext)
;;; skk-dcomp-ext.el ends here
