import { BUSINESS_TYPES, formatAsOf, formatDay } from '@aiba/shared';
import { useEffect, useRef, useState } from 'react';
import { StyleSheet, View } from 'react-native';

import { copy } from '../../copy';
import { Button, Card, InlineAlert, Text, TextField, space } from '../../ui';
import { sectorLabel } from '../today/labels';
import { findCompanies, invite, readCheck, startCheck, type Company } from './api';
import { Cancelled, codeOf, type Guard } from './guard';
import { StepTitle } from './StepTitle';

const c = copy.platform;
/** How often the page looks for the owner's "sync now". */
const LOOK_EVERY_MS = 4000;
/** R1 serves electronics only (product.md). */
const SECTOR = 'electronics';
const EMAIL = /^[^\s@<>"(),;:\\]+@[a-z0-9-]+(\.[a-z0-9-]+)+$/;

type Step =
  | { name: 'search' }
  | { name: 'check' | 'recheckDone' | 'details'; company: Company; checkId: string }
  | { name: 'code'; email: string; code: string };

export type InviteFlowProps = { guard: Guard; onChanged: () => void };

/** Find the company, confirm it by a live "sync now", and create the owner's access code (AC-8 to AC-12). */
export function InviteFlow({ guard, onChanged }: InviteFlowProps) {
  const [step, setStep] = useState<Step>({ name: 'search' });
  const restart = () => setStep({ name: 'search' });
  return (
    <Card style={styles.card}>
      {step.name === 'search' ? (
        <Search guard={guard} onStarted={(company, checkId) => setStep({ name: 'check', company, checkId })} />
      ) : null}
      {step.name === 'check' ? (
        <Check
          company={step.company}
          checkId={step.checkId}
          guard={guard}
          onPassed={() => {
            setStep({ ...step, name: step.company.state === 'linked' ? 'recheckDone' : 'details' });
            onChanged();
          }}
          onRestart={restart}
        />
      ) : null}
      {step.name === 'recheckDone' ? (
        <>
          <InlineAlert variant="success" message={c.recheckDone} />
          <Button variant="ghost" label={c.startAgain} onPress={restart} />
        </>
      ) : null}
      {step.name === 'details' ? (
        <OwnerDetails
          company={step.company}
          checkId={step.checkId}
          guard={guard}
          onCode={(email, code) => {
            setStep({ name: 'code', email, code });
            onChanged();
          }}
          onFailed={onChanged}
          onRestart={restart}
        />
      ) : null}
      {step.name === 'code' ? (
        <>
          <StepTitle focus>{c.inviteCodeTitle}</StepTitle>
          <Text variant="hero" selectable accessibilityLabel={step.code.split('').join(' ')}>
            {step.code.replace(/(.{4})(?=.)/g, '$1 ')}
          </Text>
          <Text>{c.inviteCodeOnce}</Text>
          <Text>{c.inviteNext(step.email)}</Text>
          <Button variant="primary" label={c.inviteDone} onPress={restart} />
        </>
      ) : null}
    </Card>
  );
}

/** What to tell the admin, or null when they closed the code question themselves. */
export function problemText(e: unknown): string | null {
  if (e instanceof Cancelled) return null;
  return c.problems[codeOf(e) ?? ''] ?? c.unconfirmed;
}

function Search({ guard, onStarted }: { guard: Guard; onStarted: (company: Company, checkId: string) => void }) {
  const [text, setText] = useState('');
  const [found, setFound] = useState<Company[] | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [problem, setProblem] = useState<string | null>(null);

  const run = async (what: string, work: () => Promise<void>) => {
    if (busy) return;
    setBusy(what);
    setProblem(null);
    try {
      await work();
    } catch (e) {
      const known = c.problems[codeOf(e) ?? ''];
      setProblem(e instanceof Cancelled ? null : (known ?? c.loadFailed));
    } finally {
      setBusy(null);
    }
  };
  const search = () => {
    if (text.trim().length < 3) {
      setProblem(c.findHelper);
      return;
    }
    void run('search', async () => {
      setFound(null);
      setFound(await guard(() => findCompanies(text.trim())));
    });
  };
  const choose = (company: Company) =>
    void run(company.company_id, async () => onStarted(company, await guard(() => startCheck(company))));

  return (
    <>
      <StepTitle>{c.findTitle}</StepTitle>
      <Text>{c.findBody}</Text>
      <TextField
        label={c.findLabel}
        helper={c.findHelper}
        value={text}
        onChangeText={setText}
        autoCorrect={false}
        returnKeyType="search"
        onSubmitEditing={search}
      />
      <Button variant="primary" label={c.find} loading={busy === 'search'} disabled={busy !== null} onPress={search} />
      {problem ? <InlineAlert variant="error" message={problem} /> : null}
      {found ? <InlineAlert variant="info" message={found.length === 0 ? c.findNone : c.found(found.length)} /> : null}
      {found?.map((company) => {
        const again = company.state === 'linked';
        return (
          <View key={company.company_id} style={styles.item}>
            <Text variant="cardTitle">{company.name}</Text>
            {company.books_from ? <Text color="muted">{c.booksFrom(formatDay(company.books_from))}</Text> : null}
            <Text color="muted">
              {company.last_synced_at ? c.lastSync(formatAsOf(company.last_synced_at, new Date()).text) : c.neverSynced}
            </Text>
            {company.twin ? <InlineAlert variant="info" message={c.twin} /> : null}
            {c.states[company.state] ? <Text>{c.states[company.state]}</Text> : null}
            {company.state !== 'invited' ? (
              <Button
                variant="ghost"
                label={again ? c.checkAgain : c.choose}
                accessibilityLabel={again ? c.checkAgainFor(company.name) : c.chooseFor(company.name)}
                loading={busy === company.company_id}
                disabled={busy !== null}
                onPress={() => choose(company)}
              />
            ) : null}
          </View>
        );
      })}
    </>
  );
}

type CheckProps = { company: Company; checkId: string; guard: Guard; onPassed: () => void; onRestart: () => void };

function Check({ company, checkId, guard, onPassed, onRestart }: CheckProps) {
  const [stopped, setStopped] = useState<string | null>(null);
  const [trouble, setTrouble] = useState(false);
  const latest = useRef({ onPassed, onRestart });
  useEffect(() => {
    latest.current = { onPassed, onRestart };
  });

  // One look at a time; the next is planned only when an answer has come.
  useEffect(() => {
    let timer: ReturnType<typeof setTimeout> | undefined;
    let alive = true;
    const look = async () => {
      let answer = 'waiting';
      let failed = false;
      try {
        answer = await guard(() => readCheck(checkId));
      } catch (e) {
        // The rest may pass by itself: no connection, or the Tally list does not answer.
        if (e instanceof Cancelled) answer = 'cancelled';
        else if (codeOf(e) === 'AIB88') answer = 'limit';
        else failed = true;
      }
      if (!alive) return;
      setTrouble(failed);
      if (answer === 'passed') latest.current.onPassed();
      else if (answer === 'cancelled') latest.current.onRestart();
      else if (answer === 'expired') setStopped(c.expired);
      else if (answer === 'limit') setStopped(c.problems.AIB88);
      else timer = setTimeout(() => void look(), LOOK_EVERY_MS);
    };
    timer = setTimeout(() => void look(), LOOK_EVERY_MS);
    return () => {
      alive = false;
      clearTimeout(timer);
    };
  }, [checkId, guard]);

  return (
    <>
      <StepTitle focus>{c.callTitle}</StepTitle>
      <Text>{c.callTrusted}</Text>
      <Text>{c.callWords(company.name)}</Text>
      {stopped ? (
        <InlineAlert variant="error" message={stopped} />
      ) : (
        <>
          <InlineAlert variant="info" message={c.waiting} />
          <Text color="muted">{trouble ? c.stillTrying : c.waitingHelper}</Text>
        </>
      )}
      <Button variant={stopped ? 'primary' : 'ghost'} label={stopped ? c.startAgain : c.cancel} onPress={onRestart} />
    </>
  );
}

type OwnerDetailsProps = {
  company: Company;
  checkId: string;
  guard: Guard;
  onCode: (email: string, code: string) => void;
  onFailed: () => void;
  onRestart: () => void;
};

function OwnerDetails({ company, checkId, guard, onCode, onFailed, onRestart }: OwnerDetailsProps) {
  const existing = company.state === 'no_owner';
  const [email, setEmail] = useState('');
  const [name, setName] = useState(existing ? '' : company.name.slice(0, 120));
  const [type, setType] = useState('');
  const [state, setState] = useState('');
  const [checked, setChecked] = useState(false);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState<string | null>(null);

  const cleanEmail = email.trim().toLowerCase();
  const errors = {
    email: EMAIL.test(cleanEmail) ? undefined : c.invalidEmail,
    name: existing || (name.trim() !== '' && name.trim().length <= 120 && !/sample/i.test(name)) ? undefined : c.invalidName,
    type: existing || type ? undefined : c.invalidType,
    state: existing || /^[A-Z]{2}$/.test(state) ? undefined : c.invalidState,
  };

  const submit = async () => {
    setChecked(true);
    if (busy || Object.values(errors).some(Boolean)) return;
    setBusy(true);
    setProblem(null);
    try {
      onCode(cleanEmail, await guard(() => invite(checkId, { email: cleanEmail, name: name.trim(), sector: SECTOR, type, state })));
    } catch (e) {
      setProblem(problemText(e));
      setBusy(false);
      if (!(e instanceof Cancelled)) onFailed();
    }
  };

  return (
    <>
      <InlineAlert variant="success" message={c.checked} />
      <StepTitle focus>{c.detailsTitle}</StepTitle>
      <Text>{c.detailsFor(company.name)}</Text>
      {existing ? <Text>{c.detailsExisting}</Text> : null}
      <TextField
        label={c.emailLabel}
        helper={c.emailHelper}
        value={email}
        onChangeText={setEmail}
        error={checked ? errors.email : undefined}
        keyboardType="email-address"
        inputMode="email"
        autoCapitalize="none"
        autoComplete="off"
        autoCorrect={false}
      />
      {existing ? null : (
        <>
          <TextField label={c.nameLabel} value={name} onChangeText={setName} error={checked ? errors.name : undefined} autoCorrect={false} />
          <Text>{c.sector(sectorLabel(SECTOR) ?? SECTOR)}</Text>
          <Choice label={c.typeLabel} options={BUSINESS_TYPES.map((t) => [t, c.types[t]])} value={type} onChange={setType} />
          {checked && errors.type ? <InlineAlert variant="error" message={errors.type} /> : null}
          <TextField
            label={c.stateLabel}
            helper={c.stateHelper}
            value={state}
            onChangeText={(t) => setState(t.toUpperCase().replace(/[^A-Z]/g, '').slice(0, 2))}
            error={checked ? errors.state : undefined}
            autoCapitalize="characters"
            autoCorrect={false}
          />
        </>
      )}
      {problem ? <InlineAlert variant="error" message={problem} /> : null}
      <Button variant="primary" label={c.invite} loading={busy} onPress={() => void submit()} />
      <Button variant="ghost" label={c.startAgain} disabled={busy} onPress={onRestart} />
    </>
  );
}

type ChoiceProps = { label: string; options: [string, string][]; value: string; onChange: (value: string) => void };

function Choice({ label, options, value, onChange }: ChoiceProps) {
  return (
    <View role="group" aria-label={label} style={styles.choice}>
      <Text variant="secondary">{label}</Text>
      {options.map(([key, text]) => (
        <Button key={key} variant={key === value ? 'primary' : 'ghost'} label={text} selected={key === value} onPress={() => onChange(key)} />
      ))}
    </View>
  );
}

const styles = StyleSheet.create({
  card: { gap: space.md },
  item: { gap: space.xs, paddingTop: space.md },
  choice: { gap: space.sm },
});
