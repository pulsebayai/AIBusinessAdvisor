import { useCallback, useEffect, useRef, useState } from 'react';
import { StyleSheet, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, InlineAlert, PageHeader, ScreenContainer, Text, space } from '../../ui';
import { focusTitle } from '../platform/StepTitle';
import { call, loadBusiness } from './api';
import { ConsentScreen } from './ConsentScreen';

const c = copy.company;

type State =
  | { name: 'loading' | 'error' | 'consent' }
  | { name: 'ask' | 'rejected'; businessId: string; businessName: string; tallyName: string };

/** Without a name there is nothing to confirm: the business was set up without an invitation, or there is none. */
async function load(): Promise<State> {
  try {
    const business = await loadBusiness();
    if (!business) return { name: 'consent' };
    // Also while the wording is not ready to be agreed to: a wrong company is better found early.
    const { linked, canManage, consentState } = business.connection;
    if (!linked || !canManage || consentState === 'given') return { name: 'consent' };
    const answer = (await call('consent_company', { p_business_id: business.id })) as { tally_name: string; rejected: boolean } | null;
    if (!answer) return { name: 'consent' };
    // An owner who agreed after all and withdrew later is asked again.
    return { name: answer.rejected && consentState === 'not_given' ? 'rejected' : 'ask', businessId: business.id, businessName: business.name, tallyName: answer.tally_name };
  } catch {
    return { name: 'error' };
  }
}

/** Before the consent page, an invited owner confirms that Tally's company is theirs (09, AC-17). */
export function CompanyCheck() {
  const goToday = useBackToToday();
  const titleRef = useRef<TextInstance>(null);
  const [state, setState] = useState<State>({ name: 'loading' });
  const [saving, setSaving] = useState(false);
  const [failed, setFailed] = useState(false);
  const alive = useRef(true);

  const open = useCallback(async () => {
    const next = await load();
    if (alive.current) setState(next);
  }, []);
  useEffect(() => {
    alive.current = true;
    void open();
    return () => {
      alive.current = false;
    };
  }, [open]);

  // The page changes under the reader here, so a screen reader is taken to the new title.
  const rejected = state.name === 'rejected';
  useEffect(() => {
    if (rejected) focusTitle(titleRef);
  }, [rejected]);

  if (state.name === 'consent') return <ConsentScreen />;

  const reject = async () => {
    if (saving || state.name !== 'ask') return;
    setSaving(true);
    setFailed(false);
    try {
      await call('reject_company', { p_business_id: state.businessId });
      if (alive.current) setState({ ...state, name: 'rejected' });
    } catch {
      if (alive.current) setFailed(true);
    } finally {
      if (alive.current) setSaving(false);
    }
  };

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader title={rejected ? c.rejectedTitle : c.title} titleRef={titleRef} onBack={goToday} />
      {state.name === 'loading' ? <Text color="muted">{copy.loading.generic}</Text> : null}
      {state.name === 'error' ? (
        <>
          <InlineAlert variant="error" message={copy.connection.loadFailed} />
          <Button variant="primary" label={copy.buttons.tryAgain} onPress={() => void open()} />
        </>
      ) : null}
      {state.name === 'ask' ? (
        <>
          <Card style={styles.card}>
            <Text color="muted">{c.label}</Text>
            <Text variant="cardTitle">{state.tallyName}</Text>
            <Text>{c.business(state.businessName)}</Text>
          </Card>
          <Text>{c.body}</Text>
          {failed ? <InlineAlert variant="error" message={c.saveFailed} /> : null}
          <Button variant="primary" label={c.yes} disabled={saving} onPress={() => setState({ name: 'consent' })} />
          <Button variant="ghost" label={c.no} loading={saving} onPress={() => void reject()} />
        </>
      ) : null}
      {state.name === 'rejected' ? (
        <>
          <Text>{c.rejectedBody}</Text>
          <Button variant="ghost" label={c.changed} onPress={() => setState({ name: 'consent' })} />
        </>
      ) : null}
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({ card: { gap: space.xs } });
