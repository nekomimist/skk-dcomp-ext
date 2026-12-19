;;; skk-dcomp-ext.el --- Early completion of long words in DDSKK -*- lexical-binding: t -*-

;; Version: 0.1.0
;; Package-Requires: ((emacs "29.1") (ddskk "17.1"))
;; Keywords: i18n, input method, japanese
;; SPDX-License-Identifier: MIT

;;; Commentary:

;; Enable with (add-hook 'skk-mode-hook #'skk-dcomp-ext-mode).
;; TAB selects a spelling.  Continue typing to accept, or press SPC
;; to convert the original reading.  No changes to the search programs.

;;; Code:

(require 'cl-lib)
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
  "Maximum number of characters to search before the reading."
  :type 'positive-integer)

(defcustom skk-dcomp-ext-history-size 200
  "Number of recently used spellings shared across buffers in memory.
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
  (when (> skk-dcomp-ext-history-size 0)
    (setq skk-dcomp-ext--history
          (seq-take (cons pair (delete pair skk-dcomp-ext--history))
                    skk-dcomp-ext-history-size))))

;;;###autoload
(defun skk-dcomp-ext-clear-history ()
  "Forget all shared completion history."
  (interactive)
  (setq skk-dcomp-ext--history nil))

(defun skk-dcomp-ext--katakana-pair (text)
  "Return a reading and spelling pair for katakana TEXT."
  (cons (skk-katakana-to-hiragana text) text))

(defun skk-dcomp-ext--candidates (prefix end)
  "Find candidates for PREFIX in the text before END and the dictionary."
  (save-match-data
    (save-excursion
      (let* ((start (max (point-min) (- end skk-dcomp-ext-lookback)))
             (dict (skk-dcomp-ext--dictionary prefix))
             (history (and (> skk-dcomp-ext-history-size 0)
                           (cl-remove-if-not
                            (lambda (pair)
                              (and (skk-dcomp-ext--eligible prefix (car pair))
                                   (or (member pair dict)
                                       (string-match-p "\\`[ァ-ヺー]+\\'" (cdr pair)))))
                            skk-dcomp-ext--history)))
             local)
        (dolist (pair dict)
          (goto-char end)
          (when (search-backward (cdr pair) start t)
            (push (cons (point) pair) local)))
        (goto-char start)
        (while (re-search-forward "[ァ-ヺ][ァ-ヺー]*" end t)
          (let ((pair (skk-dcomp-ext--katakana-pair (match-string-no-properties 0))))
            (when (skk-dcomp-ext--eligible prefix (car pair))
              (push (cons (match-beginning 0) pair) local))))
        (let ((pairs (append (mapcar #'cdr (sort local (lambda (a b) (> (car a) (car b)))))
                             (when (> (length prefix) 1) (append history dict))))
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
         (cons (car entry) (car (split-string (cadr entry) ";"))))))
    ;; Both q after a reading and q leaving katakana mode finish a run.
    (when (and (not skk-henkan-mode) (not skk-katakana)
               (memq this-command '(skk-insert skk-toggle-characters))
               (eq last-command-event ?q))
      (let ((end (point)))
        (save-excursion
          (skip-chars-backward "ァ-ヺー")
          (when (>= (- end (point)) 3)
            (skk-dcomp-ext--remember
             (skk-dcomp-ext--katakana-pair
              (buffer-substring-no-properties (point) end)))))))))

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
          (skk-kakutei)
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
