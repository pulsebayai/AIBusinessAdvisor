import { formatAsOf, formatDay } from '@aiba/shared';
import { useCallback, useEffect, useRef, useState } from 'react';
import { StyleSheet, View, type TextInstance } from 'react-native';

import { copy } from '../../copy';
import { lastBusiness } from '../../lib/lastBusiness';
import { useSession } from '../../lib/session';
import { useBackToToday } from '../../navigation/useBackToToday';
import { Button, Card, Chip, EmptyState, InlineAlert, PageHeader, ScreenContainer, Text, space } from '../../ui';
import { StepTitle } from '../platform/StepTitle';
import { AddPerson, problemText } from './AddPerson';
import { cancelPerson, loadPeople, removePerson, type People, type Person, type PersonInvitation } from './api';

const c = copy.people;
const when = (at: string) => formatAsOf(at, new Date()).text;

type State = { name: 'loading' | 'error' | 'notAvailable' } | { name: 'ready'; people: People };

async function load(): Promise<State> {
  try {
    const people = await loadPeople();
    return people ? { name: 'ready', people } : { name: 'notAvailable' };
  } catch {
    return { name: 'error' };
  }
}

/** Who sees this business, who is invited, and adding a delegate (10, AC-12). The server decides on every call. */
export function PeopleScreen() {
  const goToday = useBackToToday();
  const userId = useSession().session?.user.id;
  const titleRef = useRef<TextInstance>(null);
  const [state, setState] = useState<State>({ name: 'loading' });
  /** The one row whose question is open. */
  const [asking, setAsking] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState<{ good: boolean; text: string } | null>(null);
  const [stale, setStale] = useState(false);
  const alive = useRef(true);

  const reload = useCallback(async () => {
    const next = await load();
    if (!alive.current) return;
    // The page stays when a refresh fails: it may hold an access code that is shown only once.
    setStale(next.name === 'error');
    setState((now) => (next.name === 'error' && now.name === 'ready' ? now : next));
  }, []);
  useEffect(() => {
    alive.current = true;
    void reload();
    return () => {
      alive.current = false;
    };
  }, [reload]);

  if (state.name === 'notAvailable') {
    return (
      <ScreenContainer>
        <EmptyState
          title={copy.platform.notAvailableTitle}
          body={c.notAvailableBody}
          action={{ label: copy.buttons.backToToday, onPress: goToday }}
        />
      </ScreenContainer>
    );
  }

  const run = async (work: () => Promise<unknown>, done: string | null) => {
    if (busy) return;
    setBusy(true);
    setResult(null);
    try {
      await work();
      if (done === null) {
        // They left: Today must not read it as access that was taken away.
        if (userId) await lastBusiness.clear(userId).catch(() => undefined);
        goToday();
        return;
      }
      setResult({ good: true, text: done });
    } catch (e) {
      setResult({ good: false, text: problemText(e) });
    }
    await reload();
    setAsking(null);
    setBusy(false);
  };
  type Row = { key: string; label: string; name?: string; question: string; confirm: string; work: () => Promise<unknown>; done: string | null };
  /** A button that first asks. */
  const action = (row: Row) =>
    asking === row.key ? (
      <>
        <InlineAlert variant="info" message={row.question} />
        <Button variant="primary" label={row.confirm} loading={busy} onPress={() => void run(row.work, row.done)} />
        <Button variant="ghost" label={c.keep} disabled={busy} onPress={() => setAsking(null)} />
      </>
    ) : (
      <Button
        variant="ghost"
        label={row.label}
        accessibilityLabel={row.name}
        disabled={busy}
        onPress={() => {
          setResult(null);
          setAsking(row.key);
        }}
      />
    );

  const person = (people: People, p: Person) => {
    const email = p.email ?? c.unknownEmail;
    const work = () => removePerson(people.businessId, p.user_id);
    return (
      <View key={p.user_id} style={styles.item}>
        <Text>{p.is_me ? c.you(email) : email}</Text>
        <Chip variant="neutral" label={c.roles[p.role] ?? p.role} />
        <Text color="muted">{p.added_by ? c.addedBy(p.added_by, when(p.added_at)) : c.added(when(p.added_at))}</Text>
        {p.role !== 'delegate'
          ? null
          : p.is_me
            ? action({ key: p.user_id, label: c.leave, question: c.leaveQuestion, confirm: c.leaveConfirm, work, done: null })
            : people.canRemove
              ? action({ key: p.user_id, label: c.remove, name: c.removeFor(email), question: c.removeQuestion(email), confirm: c.removeConfirm, work, done: c.done.removed })
              : null}
      </View>
    );
  };
  const invitation = (i: PersonInvitation) => {
    const open = i.state === 'ready' || i.state === 'waiting_notice';
    return (
      <View key={i.id} style={styles.item}>
        <Text>{i.email}</Text>
        <Chip variant={open ? 'info' : 'neutral'} label={c.states[i.state] ?? i.state} />
        <Text color="muted">{c.invitedBy(i.invited_by ?? c.formerPerson, when(i.created_at))}</Text>
        {open ? <Text color="muted">{c.until(formatDay(i.expires_at))}</Text> : null}
        {open && i.can_cancel
          ? action({ key: i.id, label: c.cancelInvite, name: c.cancelInviteFor(i.email), question: c.cancelQuestion, confirm: c.cancelConfirm, work: () => cancelPerson(i.id), done: c.done.cancelled })
          : null}
      </View>
    );
  };

  return (
    <ScreenContainer titleRef={titleRef}>
      <PageHeader title={c.title} titleRef={titleRef} onBack={goToday} />
      {state.name === 'loading' ? <Text color="muted">{copy.loading.generic}</Text> : null}
      {state.name === 'error' ? (
        <>
          <InlineAlert variant="error" message={c.loadFailed} />
          <Button
            variant="primary"
            label={copy.buttons.tryAgain}
            onPress={() => {
              setState({ name: 'loading' });
              void reload();
            }}
          />
        </>
      ) : null}
      {state.name === 'ready' ? (
        <>
          {result ? <InlineAlert variant={result.good ? 'success' : 'error'} message={result.text} /> : null}
          {stale ? (
            <>
              <InlineAlert variant="error" message={c.refreshFailed} />
              <Button variant="ghost" label={copy.buttons.tryAgain} onPress={() => void reload()} />
            </>
          ) : null}
          <Card style={styles.card}>
            <StepTitle>{c.listTitle(state.people.businessName)}</StepTitle>
            {state.people.people.map((p) => person(state.people, p))}
          </Card>
          <AddPerson people={state.people} onChanged={reload} />
          <Card style={styles.card}>
            <StepTitle>{c.invitationsTitle}</StepTitle>
            {state.people.invitations.length === 0 ? <Text>{c.noInvitations}</Text> : state.people.invitations.map(invitation)}
          </Card>
        </>
      ) : null}
    </ScreenContainer>
  );
}

const styles = StyleSheet.create({
  card: { gap: space.md },
  item: { gap: space.xs, paddingTop: space.sm },
});
