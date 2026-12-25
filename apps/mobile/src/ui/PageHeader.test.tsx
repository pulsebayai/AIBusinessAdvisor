/**
 * 04b step 1 (shared page parts): PageHeader { title, titleRef?, freshness?, onBack }.
 * A 44 × 44 "Back to Today" button, then the title (role header); the freshness line only when given.
 * With ScreenContainer, the title gets focus on open, as Today's title does.
 */
import { fireEvent, render, screen } from '@testing-library/react-native';
import { createRef } from 'react';
import { StyleSheet, type TextInstance } from 'react-native';

import { PageHeader } from './PageHeader';

describe('PageHeader', () => {
  it('shows the title as a header and calls onBack from "Back to Today"', async () => {
    const onBack = jest.fn();
    await render(<PageHeader title="Data connection" onBack={onBack} />);
    expect(screen.getByRole('header', { name: 'Data connection' })).toBeOnTheScreen();
    await fireEvent.press(screen.getByRole('button', { name: 'Back to Today' }));
    expect(onBack).toHaveBeenCalledTimes(1);
  });

  it('the back button is at least 44 × 44', async () => {
    await render(<PageHeader title="Data connection" onBack={jest.fn()} />);
    const style = StyleSheet.flatten(screen.getByRole('button', { name: 'Back to Today' }).props.style);
    expect(style.width).toBeGreaterThanOrEqual(44);
    expect(style.height).toBeGreaterThanOrEqual(44);
  });

  it('shows the freshness line only when given', async () => {
    const view = await render(<PageHeader title="Data connection" onBack={jest.fn()} />);
    expect(screen.queryByLabelText(/^Data status:/)).not.toBeOnTheScreen();
    await view.rerender(
      <PageHeader
        title="Data connection"
        onBack={jest.fn()}
        freshness={{ state: 'never', text: 'Not yet synced with Tally' }}
      />,
    );
    expect(screen.getByLabelText('Data status: Not yet synced with Tally')).toBeOnTheScreen();
  });

  it('gives the title to titleRef, so the page can focus it on open', async () => {
    const titleRef = createRef<TextInstance>();
    await render(<PageHeader title="Data connection" titleRef={titleRef} onBack={jest.fn()} />);
    expect(titleRef.current).not.toBeNull();
  });
});
