import type { ReactNode } from 'react';

interface PhoneFrameProps {
  dir: 'ltr' | 'rtl';
  lang: string;
  /**
   * The colour of whatever is on screen at its top and bottom edges. Inside the
   * phone apps the status bar and the gesture line sit over strips of
   * `.viewport`'s own background, so this keeps those strips the same colour as
   * the screen between them. Only the opening chooser is dark.
   */
  tone?: 'light' | 'dark';
  children: ReactNode;
}

/**
 * The device shell the prototype is presented in: a bezel on desktop, and a
 * plain full-bleed surface once the viewport is phone sized (see global.css).
 *
 * `.safe` is the box every screen, tab bar and overlay is positioned in. Its
 * edges are the safe-area insets, so in the phone apps nothing is drawn under
 * the status bar or the navigation bar; everywhere else the insets are zero
 * and it is the same size as `.viewport`.
 */
export function PhoneFrame({ dir, lang, tone = 'light', children }: PhoneFrameProps) {
  return (
    <div className="stage">
      <div className="bezel">
        <div className="viewport" dir={dir} lang={lang} data-tone={tone}>
          <div className="notch" aria-hidden="true" />
          <div className="safe">{children}</div>
        </div>
      </div>
    </div>
  );
}
