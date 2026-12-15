import { test, expect } from '@playwright/test';

const MSG_TEL = 'Indiquez un numéro camerounais : 9 chiffres commençant par 6 (le +237 est facultatif).';
const CORS = {
  'access-control-allow-origin': '*',
  'access-control-allow-headers': '*',
  'access-control-allow-methods': 'POST, GET, OPTIONS',
};

function semaineVide() {
  return {
    offsetWeeks: 0,
    label: 'Semaine du 15/12',
    canGoBack: true,
    editable: true,
    seuilActif: 75,
    seuilCritique: 50,
    score: 0,
    cloturee: false,
    joursEcoules: 2,
    jourCourant: 6,
    validation: 'À valider',
    statut: 'Disciple actif',
    commentaire: '',
    serie: null,
    essai: null,
    groupe: null,
    eglise: 'ICC Yaoundé - Eglise Principale',
    detail: [],
    autres: { enseignements: '', programmes: '' },
    criteresJour: [{
      id: 'bible',
      label: 'Lecture biblique',
      prevus: [true, true, true, true, true, true, true],
      jours: [false, false, false, false, false, false, false],
      absences: [null, null, null, null, null, null, null],
    }],
    criteresSemaine: [{
      id: 'jeune',
      label: 'Jeûne',
      elements: [{ label: 'Jeûne du mercredi', fait: false }],
    }],
    programmes: {
      label: 'Programmes',
      liste: [{
        id: 'culte-1',
        nom: 'Culte 1',
        horaire: 'Dimanche 09:00',
        type: 'fixe',
        date: '',
        aVenir: false,
        present: false,
        alHeure: false,
        absence: null,
      }],
    },
    ponctualite: null,
  };
}

function ficheSuperviseur(semaine) {
  return {
    slug: 'disc-1',
    name: 'Awa Test',
    telephone: '671000000',
    inscrit: null,
    ficheComplete: false,
    statut: 'Disciple actif',
    note: '',
    statuts: [],
    transitions: [],
    history: [{ score: null, long: 'S1' }],
    semaine: semaine,
  };
}

test.beforeEach(async ({ page }) => {
  const erreurs = [];
  page.on('pageerror', (e) => erreurs.push(e.message));
  page.erreursPage = erreurs;
  page.appels = [];
  page.repondreAppel = () => null;
  await page.route('**/config.js', (route) => route.fulfill({
    status: 200,
    contentType: 'application/javascript; charset=utf-8',
    body: 'window.DISCIPOLAT_SUPABASE_URL="https://example.invalid";window.DISCIPOLAT_SUPABASE_ANON_KEY="cle-de-test-locale";\n',
  }));
  await page.route('**://example.invalid/**', async (route) => {
    const req = route.request();
    if (!req.url().includes('/rest/v1/rpc/appel')) {
      await route.abort();
      return;
    }
    if (req.method() === 'OPTIONS') {
      await route.fulfill({ status: 204, headers: CORS, body: '' });
      return;
    }
    const body = req.postDataJSON();
    page.appels.push(body);
    const result = await page.repondreAppel(body);
    await route.fulfill({
      status: 200,
      headers: Object.assign({ 'content-type': 'application/json' }, CORS),
      body: JSON.stringify({ ok: true, result: result }),
    });
  });
});

test.afterEach(async ({ page }) => {
  expect(page.erreursPage, page.erreursPage.join('\n')).toEqual([]);
});

async function accueil(page) {
  await page.goto('/index.html');
  await expect(page.locator('#view-select')).toBeVisible();
  await expect(page.locator('#view-register')).toBeHidden();
  await expect(page.locator('#adminLinkRow')).toBeHidden();
}

async function envoyerIdentifiant(page, valeur) {
  await page.locator('#loginTel').fill(valeur);
  await page.locator('#loginForm button[type="submit"]').click();
}

async function retourAccueil(page) {
  if (await page.locator('#view-pin').isVisible()) await page.locator('#pinBack').click();
  if (await page.locator('#view-register').isVisible()) await page.locator('#regBack').click();
  await expect(page.locator('#view-select')).toBeVisible();
}

test('parcours public : accueil, téléphone, admin, navigation, cases', async ({ page }) => {
  await accueil(page);
  await expect(page.getByRole('heading', { name: 'Discipolat' })).toBeVisible();
  await expect(page.getByRole('button', { name: 'Je m\'inscris' })).toBeVisible();
  await expect(page.getByText('Le superviseur entre l\'identifiant admin')).toHaveCount(0);

  for (const mauvais of ['', '123', '512345678', '67123456', 'adminn']) {
    await envoyerIdentifiant(page, mauvais);
    await expect(page.locator('#loginError')).toHaveText(MSG_TEL);
    await expect(page.locator('#view-pin')).toBeHidden();
    await expect(page.locator('#view-select')).toBeVisible();
  }

  for (const admin of ['admin', 'Admin', 'ADMIN', ' admin ']) {
    await envoyerIdentifiant(page, admin);
    await expect(page.locator('#loginError')).toHaveText('');
    await expect(page.locator('#view-pin')).toBeVisible();
    await expect(page.locator('#pinTitle')).toHaveText('Espace Superviseur');
    await expect(page.locator('#pinSub')).toHaveText('Entrez le code superviseur.');
    await expect(page.locator('#view-select')).toBeHidden();
    await page.locator('#pinBack').click();
    await expect(page.locator('#view-select')).toBeVisible();
  }

  for (const tel of ['671234567', '6 71 23 45 67', '+237 671 23 45 67', '00237671234567']) {
    await envoyerIdentifiant(page, tel);
    await expect(page.locator('#loginError')).toHaveText('');
    await expect(page.locator('#view-pin')).toBeVisible();
    await expect(page.locator('#pinTitle')).toHaveText('Votre code');
    await expect(page.locator('#pinSub')).toContainText('Entrez votre code à 4 chiffres');
    await expect(page.locator('#pinError')).toHaveText('');
    await page.locator('#pinBack').click();
  }

  expect(page.appels.map((a) => a.fn)).not.toContain('loginOrRegister');
  expect(page.appels.map((a) => a.fn)).not.toContain('connexionTelephone');

  await page.getByRole('button', { name: 'Je m\'inscris' }).click();
  await expect(page.locator('#view-register')).toBeVisible();
  await expect(page.locator('#view-select')).toBeHidden();
  await expect(page.locator('span.checkbox')).toHaveCount(0);

  const formations = page.locator('#regFormations input[type="checkbox"]');
  await expect(formations).toHaveCount(3);
  const formation201 = page.locator('#regFormations .check-row', { hasText: 'Formation 201' });
  await formation201.locator('.row-text').click();
  await expect(formation201.locator('input')).toBeChecked();
  await expect(formation201).toHaveClass(/on/);
  await formation201.locator('input').click();
  await expect(formation201.locator('input')).not.toBeChecked();
  await expect(formation201).not.toHaveClass(/\bon\b/);

  const formation001 = page.locator('#regFormations input[type="checkbox"]').first();
  await formation001.click();
  await expect(formation001).toBeChecked();

  await expect(page.locator('#regDeps')).toBeHidden();
  await page.locator('.oui-non[data-champ="baptise"] button', { hasText: 'Oui' }).click();
  await expect(page.locator('.oui-non[data-champ="baptise"] button', { hasText: 'Oui' })).toHaveAttribute('aria-pressed', 'true');
  await page.locator('.oui-non[data-champ="baptise"] button', { hasText: 'Non' }).click();
  await expect(page.locator('.oui-non[data-champ="baptise"] button', { hasText: 'Oui' })).toHaveAttribute('aria-pressed', 'false');
  await page.locator('.oui-non[data-champ="baptise"] button', { hasText: 'Oui' }).click();

  await page.locator('.oui-non[data-champ="star"] button', { hasText: 'Oui' }).click();
  await expect(page.locator('#regStarWrap')).toBeVisible();
  const deps = page.locator('#regDeps input[type="checkbox"]');
  await expect(deps).toHaveCount(24);
  const accueilDep = page.locator('#regDeps .check-row', { hasText: /^Accueil$/ });
  await accueilDep.click();
  await expect(accueilDep.locator('input')).toBeChecked();
  await accueilDep.click();
  await expect(accueilDep.locator('input')).not.toBeChecked();
  const autre = page.locator('#regDeps .check-row', { hasText: 'Autre département' });
  await autre.click();
  await expect(page.locator('#regDepAutreWrap')).toBeVisible();
  await autre.click();
  await expect(page.locator('#regDepAutreWrap')).toBeHidden();
  await accueilDep.click();

  await page.locator('.oui-non[data-champ="impact"] button', { hasText: 'Oui' }).click();
  await expect(page.locator('#regImpactWrap')).toBeVisible();
  await page.locator('.oui-non[data-champ="impact"] button', { hasText: 'Non' }).click();
  await expect(page.locator('#regImpactWrap')).toBeHidden();
  await page.locator('.oui-non[data-champ="disciples"] button', { hasText: 'Oui' }).click();
  await expect(page.locator('#regDisciplesWrap')).toBeVisible();
  await page.locator('.oui-non[data-champ="disciples"] button', { hasText: 'Non' }).click();
  await expect(page.locator('#regDisciplesWrap')).toBeHidden();

  await page.locator('#regPrenom').fill('Awa');
  await page.locator('#regNom').fill('Ngo');
  await page.locator('#regTel').fill('671234567');
  await page.locator('#regForm button[type="submit"]').click();
  await expect(page.locator('#regError')).toHaveText('Choisissez votre église.');
  await expect(accueilDep.locator('input')).toBeChecked();

  page.repondreAppel = (body) => {
    if (body.fn === 'getProgrammesEglise') return [{ nom: 'Culte 1', horaire: 'Dimanche 09:00' }];
    return null;
  };
  await page.locator('#regEglise').selectOption({ label: 'ICC Yaoundé - Eglise Principale' });
  await expect(page.locator('#progEgliseHint')).toContainText('Programmes enregistrés');
  await accueilDep.click();
  await expect(accueilDep.locator('input')).not.toBeChecked();
  await page.locator('#regForm button[type="submit"]').click();
  await expect(page.locator('#regError')).toHaveText('Cochez au moins un département.');
  await accueilDep.click();
  await expect(accueilDep.locator('input')).toBeChecked();
  await page.locator('#regForm button[type="submit"]').click();
  await expect(page.locator('#regError')).toHaveText('');
  await expect(page.locator('#pinTitle')).toHaveText('Choisissez votre code');
  expect(page.appels.map((a) => a.fn)).toContain('getProgrammesEglise');
  expect(page.appels.map((a) => a.fn)).not.toContain('inscrire');
  await page.locator('#pinBack').click();
  await expect(page.locator('#view-register')).toBeVisible();
  await expect(accueilDep.locator('input')).toBeChecked();
  await expect(formation001).toBeChecked();

  await page.locator('#regBack').click();
  await expect(page.locator('#view-select')).toBeVisible();
  await retourAccueil(page);
});

test('identifiant admin et le code ouvrent l\'espace superviseur', async ({ page }) => {
  page.repondreAppel = (body) => {
    if (body.fn === 'loginOrRegister') {
      return { status: 'ok', token: 'jeton-admin', role: 'admin', name: 'Superviseur', slug: 'admin' };
    }
    if (body.fn === 'getAdminDashboard') {
      return {
        offsetWeeks: 0,
        label: 'Semaine du 15/12',
        canGoBack: false,
        average: 0,
        enCours: true,
        vert: 0,
        orange: 0,
        rouge: 0,
        joursEcoules: 2,
        seuilActif: 75,
        seuilCritique: 50,
        enAttente: 0,
        absencesEnAttente: 0,
        alertes: [],
        aValider: 0,
        rows: [],
        autres: [],
        teamHistory: [],
      };
    }
    return null;
  };
  await accueil(page);
  await envoyerIdentifiant(page, 'admin');
  await expect(page.locator('#pinTitle')).toHaveText('Espace Superviseur');
  for (const chiffre of ['1', '2', '3', '4']) {
    await page.locator('#keypad').getByRole('button', { name: chiffre, exact: true }).click();
  }
  await expect(page.locator('#view-admin')).toBeVisible();
  await expect(page.locator('#topHello')).toHaveText('Espace');
  await expect(page.locator('#topName')).toHaveText('Superviseur');
  const login = page.appels.find((a) => a.fn === 'loginOrRegister');
  expect(login.args).toEqual(['admin', '1234']);
});

test('classique.html ouvre l\'accueil', async ({ page }) => {
  await page.goto('/classique.html');
  await expect(page).toHaveURL(/index\.html/);
  await expect(page.locator('#view-select')).toBeVisible();
  await expect(page.locator('#adminLinkRow')).toBeHidden();
});

test('une case de semaine et un programme appellent le serveur, sans code', async ({ page }) => {
  const etat = semaineVide();
  page.repondreAppel = (body) => {
    if (body.fn === 'setCritereSemaine') {
      etat.criteresSemaine[0].elements[body.args[3]].fait = body.args[4];
    }
    if (body.fn === 'setCritereJour') {
      const idx = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'].indexOf(body.args[3]);
      etat.criteresJour[0].jours[idx] = body.args[4];
    }
    if (body.fn === 'setPresence') {
      const p = etat.programmes.liste.find((x) => x.id === body.args[2]);
      p.present = body.args[3];
      p.alHeure = body.args[4];
    }
    return JSON.parse(JSON.stringify(etat));
  };

  await accueil(page);
  await page.evaluate((v) => {
    session = { token: 'session-locale', role: 'disciple', statut: 'Disciple actif' };
    goto('view-disciple');
    renderWeek(v);
  }, etat);

  const caseJeune = page.locator('#weeklyList input[type="checkbox"]');
  await expect(caseJeune).toHaveCount(1);
  await expect(caseJeune).not.toBeChecked();
  await page.locator('#weeklyList .row-text').click();
  await expect(caseJeune).toBeChecked();
  await expect.poll(() => page.appels.filter((a) => a.fn === 'setCritereSemaine').length).toBe(1);
  const coche = page.appels.find((a) => a.fn === 'setCritereSemaine');
  expect(coche.args[2]).toBe('jeune');
  expect(coche.args[3]).toBe(0);
  expect(coche.args[4]).toBe(true);
  expect(coche.args[0]).toBe('session-locale');

  await page.locator('#weeklyList .row-text').click();
  await expect(caseJeune).not.toBeChecked();
  await expect.poll(() => page.appels.filter((a) => a.fn === 'setCritereSemaine').length).toBe(2);
  expect(page.appels.filter((a) => a.fn === 'setCritereSemaine')[1].args[4]).toBe(false);

  await page.locator('#dailyList .day-btn').first().click();
  await expect.poll(() => page.appels.some((a) => a.fn === 'setCritereJour' && a.args[3] === 'Lun' && a.args[4] === true)).toBe(true);

  await page.locator('#progList [data-k="present"]').click();
  await expect.poll(() => page.appels.some((a) => a.fn === 'setPresence' && a.args[2] === 'culte-1' && a.args[3] === true && a.args[4] === false)).toBe(true);
  await expect(page.locator('#progList [data-k="present"]')).toContainText('Présent');
  await page.locator('#progList [data-k="heure"]').click();
  await expect.poll(() => page.appels.some((a) => a.fn === 'setPresence' && a.args[3] === true && a.args[4] === true)).toBe(true);
});

test('le superviseur corrige une case et un programme, sans code', async ({ page }) => {
  const etat = semaineVide();
  page.repondreAppel = (body) => {
    if (body.fn !== 'corrigerCase') return ficheSuperviseur(etat);
    const cible = body.args[3];
    if (cible.type === 'semaine') etat.criteresSemaine[0].elements[Number(cible.element)].fait = cible.valeur;
    if (cible.type === 'jour') {
      const idx = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'].indexOf(cible.element);
      etat.criteresJour[0].jours[idx] = cible.valeur;
    }
    if (cible.type === 'present' || cible.type === 'alHeure') {
      const p = etat.programmes.liste.find((x) => x.id === cible.element);
      if (cible.type === 'present') {
        p.present = cible.valeur;
        if (!cible.valeur) p.alHeure = false;
      } else {
        p.alHeure = cible.valeur;
        if (cible.valeur) p.present = true;
      }
    }
    return ficheSuperviseur(JSON.parse(JSON.stringify(etat)));
  };

  await accueil(page);
  await page.evaluate((d) => {
    session = { token: 'session-locale', role: 'admin' };
    detOffset = 0;
    renderDetail(d);
    show('detailOverlay');
  }, ficheSuperviseur(etat));

  const caseJeune = page.locator('#detBody input[type="checkbox"]');
  await expect(caseJeune).not.toBeChecked();
  await page.locator('#detBody .check-row .row-text').click();
  await expect(caseJeune).toBeChecked();
  await expect.poll(() => page.appels.filter((a) => a.fn === 'corrigerCase').length).toBe(1);
  expect(page.appels[0].args[3]).toEqual({ type: 'semaine', critere: 'jeune', element: '0', valeur: true });

  await page.locator('#detBody .check-row .row-text').click();
  await expect(caseJeune).not.toBeChecked();
  await expect.poll(() => page.appels.filter((a) => a.fn === 'corrigerCase').length).toBe(2);
  expect(page.appels[1].args[3].valeur).toBe(false);

  await page.locator('#detBody [data-t="present"]').click();
  await expect.poll(() => page.appels.some((a) => a.fn === 'corrigerCase' && a.args[3].type === 'present' && a.args[3].valeur === true && a.args[3].element === 'culte-1')).toBe(true);
  await page.locator('#detBody [data-t="alHeure"]').click();
  await expect.poll(() => page.appels.some((a) => a.fn === 'corrigerCase' && a.args[3].type === 'alHeure' && a.args[3].valeur === true)).toBe(true);

  await page.locator('#detBody [data-t="jour"]').first().click();
  await expect.poll(() => page.appels.some((a) => a.fn === 'corrigerCase' && a.args[3].type === 'jour' && a.args[3].element === 'Lun' && a.args[3].valeur === true)).toBe(true);
});

test('une semaine sans ligne reste modifiable', async ({ page }) => {
  page.repondreAppel = (body) => (body.fn === 'setCritereSemaine' ? semaineVide() : null);
  await accueil(page);
  const sansLigne = semaineVide();
  sansLigne.editable = null;
  await page.evaluate((v) => {
    session = { token: 'session-locale', role: 'disciple' };
    goto('view-disciple');
    renderWeek(v);
  }, sansLigne);
  await expect(page.locator('#roChip')).toBeHidden();
  const box = page.locator('#weeklyList input[type="checkbox"]');
  await expect(box).toBeEnabled();
  await box.click();
  await expect.poll(() => page.appels.some((a) => a.fn === 'setCritereSemaine' && a.args[4] === true)).toBe(true);
  const fermee = semaineVide();
  fermee.editable = false;
  await page.evaluate((v) => renderWeek(v), fermee);
  await expect(page.locator('#weeklyList input[type="checkbox"]')).toBeDisabled();
  await expect(page.locator('#roChip')).toBeVisible();
  await expect(page.locator('#progList [data-k="present"]')).toBeDisabled();
});
