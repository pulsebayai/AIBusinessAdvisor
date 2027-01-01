import { CompanyCheck } from '../../src/features/connection/CompanyCheck';

/** Consent (route `/consent`, 04b), after an invited owner has confirmed the company (09). */
export default function ConsentRoute() {
  return <CompanyCheck />;
}
