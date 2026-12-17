const money = new Intl.NumberFormat("en-US", { style: "currency", currency: "USD" });
const preferencesKey = "pantrycents.web.preferences.v1";
const inputLimits = Object.freeze({
  email: 254,
  password: 256,
  groceryItem: 200,
  groceryListItems: 500,
  verificationCode: 8,
});

const storeColors = {
  Amazon: "#315f86",
  "Amazon Fresh": "#167c80",
  Publix: "#2f6b3f",
  Aldi: "#a55d16",
  "Sam's Club": "#6b4fa3",
  Kroger: "#c83b32",
};

const els = {
  authGate: document.querySelector("#authGate"),
  authContent: document.querySelector("#authContent"),
  authStatus: document.querySelector("#authStatus"),
  appView: document.querySelector("#appView"),
  catalogStatus: document.querySelector("#catalogStatus"),
  accountEmail: document.querySelector("#accountEmail"),
  syncStatus: document.querySelector("#syncStatus"),
  syncButton: document.querySelector("#syncButton"),
  signOutButton: document.querySelector("#signOutButton"),
  addItemForm: document.querySelector("#addItemForm"),
  addItemInput: document.querySelector("#addItemInput"),
  checklist: document.querySelector("#checklist"),
  clearCheckedButton: document.querySelector("#clearCheckedButton"),
  listCount: document.querySelector("#listCount"),
  listCounts: document.querySelector("#listCounts"),
  storeToggles: document.querySelector("#storeToggles"),
  storeCount: document.querySelector("#storeCount"),
  zipInput: document.querySelector("#zipInput"),
  analyzeButton: document.querySelector("#analyzeButton"),
  splitTotal: document.querySelector("#splitTotal"),
  singleStore: document.querySelector("#singleStore"),
  matchedCount: document.querySelector("#matchedCount"),
  avgServing: document.querySelector("#avgServing"),
  updatedStatus: document.querySelector("#updatedStatus"),
  resultsStatus: document.querySelector("#resultsStatus"),
  itemsBody: document.querySelector("#itemsBody"),
  storePlans: document.querySelector("#storePlans"),
  missingPanel: document.querySelector("#missingPanel"),
  missingList: document.querySelector("#missingList"),
  missingCount: document.querySelector("#missingCount"),
  toast: document.querySelector("#toast"),
};

const state = {
  config: null,
  supabase: null,
  session: null,
  activeUserID: null,
  activeListID: null,
  entries: [],
  stores: [],
  selectedStores: [],
  editingItemID: null,
  authMode: "sign-in",
  pendingEmail: "",
  recoveryInProgress: false,
  authBusy: false,
  appLoadingUserID: null,
  saveTimer: null,
  saveRevision: 0,
  saveInFlight: false,
  saveQueued: false,
  analysisTimer: null,
  analysisRevision: 0,
  toastTimer: null,
};

async function init() {
  bindStaticEvents();
  refreshIcons();

  try {
    state.config = await getJson("/api/web-config");
    if (!state.config.supabase_configured) {
      throw new Error("PantryCents web sign-in needs its public Supabase key on the server.");
    }
    if (!window.supabase?.createClient) {
      throw new Error("The secure sign-in library could not load. Check the internet connection and refresh.");
    }

    state.supabase = window.supabase.createClient(
      state.config.supabase_url,
      state.config.supabase_anon_key,
      {
        auth: {
          storageKey: "pantrycents-web-auth",
          persistSession: true,
          autoRefreshToken: true,
          detectSessionInUrl: true,
          flowType: "pkce",
        },
      },
    );

    state.supabase.auth.onAuthStateChange((event, session) => {
      state.session = session;
      window.setTimeout(() => handleAuthState(event, session), 0);
    });

    const { data, error } = await state.supabase.auth.getSession();
    if (error) throw error;
    state.session = data.session;
    await handleAuthState("INITIAL_SESSION", data.session);
  } catch (error) {
    state.authMode = "configuration-error";
    renderAuth();
    showAuthMessage(formatError(error));
  }
}

function bindStaticEvents() {
  els.addItemForm.addEventListener("submit", addItem);
  els.checklist.addEventListener("click", handleChecklistClick);
  els.checklist.addEventListener("submit", handleChecklistSubmit);
  els.clearCheckedButton.addEventListener("click", clearCheckedItems);
  els.analyzeButton.addEventListener("click", analyze);
  els.syncButton.addEventListener("click", reloadCloudList);
  els.signOutButton.addEventListener("click", signOut);
  bindAccountSettings();
  els.zipInput.addEventListener("input", () => {
    els.zipInput.value = cleanZipInput(els.zipInput.value);
    els.zipInput.setCustomValidity(isValidZip(els.zipInput.value) ? "" : "Enter a 5-digit ZIP code.");
  });
  els.zipInput.addEventListener("change", () => {
    savePreferences();
    scheduleAnalysis();
  });
  els.storeToggles.addEventListener("change", () => {
    state.selectedStores = Array.from(els.storeToggles.querySelectorAll("input:checked"))
      .map((input) => input.value);
    updateStoreCount();
    savePreferences();
    scheduleAnalysis();
  });
}

async function handleAuthState(event, session) {
  if (event === "PASSWORD_RECOVERY" && session) {
    state.recoveryInProgress = true;
    state.authMode = "new-password";
    showAuthGate();
    return;
  }
  if (state.recoveryInProgress) return;
  if (!session?.user) {
    if (event === "SIGNED_OUT" || state.activeUserID) resetAppState();
    showAuthGate();
    return;
  }

  if (state.activeUserID === session.user.id && !els.appView.classList.contains("hidden")) {
    els.accountEmail.textContent = session.user.email || "PantryCents account";
    return;
  }
  await openApp(session);
}

function showAuthGate() {
  els.appView.classList.add("hidden");
  els.authGate.classList.remove("hidden");
  if (state.authMode === "configuration-error") return;
  if (!["verify-signup", "recovery-request", "recovery-code", "new-password"].includes(state.authMode)) {
    state.authMode = "sign-in";
  }
  renderAuth();
}

function renderAuth() {
  clearAuthMessage();
  const renderers = {
    "sign-in": renderSignIn,
    "sign-up": renderSignUp,
    "verify-signup": renderSignupVerification,
    "recovery-request": renderRecoveryRequest,
    "recovery-code": renderRecoveryCode,
    "new-password": renderNewPassword,
    "configuration-error": renderConfigurationError,
  };
  els.authContent.innerHTML = (renderers[state.authMode] || renderSignIn)();
  bindAuthEvents();
  refreshIcons();
  window.setTimeout(() => els.authContent.querySelector("input")?.focus(), 0);
}

function renderSignIn() {
  return `
    <div class="auth-copy">
      <h1 id="authTitle">Welcome back</h1>
      <p>Sign in to open the grocery list shared with your iPhone.</p>
    </div>
    ${googleButton()}
    ${googleDivider()}
    <form class="auth-form" id="signInForm">
      ${emailField(state.pendingEmail)}
      ${passwordField("password", "Password")}
      <button class="auth-submit-button" type="submit">Sign in</button>
    </form>
    <div class="auth-links">
      <button class="text-button" type="button" data-auth-mode="recovery-request">Forgot password?</button>
      <button class="text-button" type="button" data-auth-mode="sign-up">Create account</button>
    </div>
  `;
}

function renderSignUp() {
  return `
    <div class="auth-copy">
      <h1 id="authTitle">Create your account</h1>
      <p>Your list stays private and follows you between PantryCents devices.</p>
    </div>
    ${googleButton("Continue with Google")}
    ${googleDivider()}
    <form class="auth-form" id="signUpForm">
      ${emailField(state.pendingEmail)}
      ${passwordField("password", "Password", "At least 8 characters")}
      ${passwordField("confirmPassword", "Confirm password")}
      <button class="auth-submit-button" type="submit">Create account</button>
    </form>
    <div class="auth-links">
      <button class="text-button" type="button" data-auth-mode="sign-in">Already have an account?</button>
    </div>
  `;
}

function renderSignupVerification() {
  return `
    <div class="auth-copy">
      <h1 id="authTitle">Check your email</h1>
      <p>Enter the 8-digit verification code sent to ${escapeHtml(state.pendingEmail)}.</p>
    </div>
    <form class="auth-form" id="verifySignupForm">
      <label>
        Verification code
        <input name="code" inputmode="numeric" autocomplete="one-time-code" maxlength="8" pattern="[0-9]{8}" placeholder="00000000" required>
      </label>
      <button class="auth-submit-button" type="submit">Verify email</button>
    </form>
    <div class="auth-links">
      <button class="text-button" id="resendSignupButton" type="button">Send another code</button>
      <button class="text-button" type="button" data-auth-mode="sign-in">Back to sign in</button>
    </div>
  `;
}

function renderRecoveryRequest() {
  return `
    <div class="auth-copy">
      <h1 id="authTitle">Reset your password</h1>
      <p>We will send the same 8-digit recovery code used by the iPhone app.</p>
    </div>
    <form class="auth-form" id="recoveryRequestForm">
      ${emailField(state.pendingEmail)}
      <button class="auth-submit-button" type="submit">Send reset code</button>
    </form>
    <div class="auth-links">
      <button class="text-button" type="button" data-auth-mode="sign-in">Back to sign in</button>
    </div>
  `;
}

function renderRecoveryCode() {
  return `
    <div class="auth-copy">
      <h1 id="authTitle">Enter reset code</h1>
      <p>Use the 8-digit code sent to ${escapeHtml(state.pendingEmail)}.</p>
    </div>
    <form class="auth-form" id="recoveryCodeForm">
      <label>
        Reset code
        <input name="code" inputmode="numeric" autocomplete="one-time-code" maxlength="8" pattern="[0-9]{8}" placeholder="00000000" required>
      </label>
      <button class="auth-submit-button" type="submit">Continue</button>
    </form>
    <div class="auth-links">
      <button class="text-button" id="resendRecoveryButton" type="button">Send another code</button>
      <button class="text-button" type="button" data-auth-mode="recovery-request">Use another email</button>
    </div>
  `;
}

function renderNewPassword() {
  return `
    <div class="auth-copy">
      <h1 id="authTitle">Choose a new password</h1>
      <p>Use at least 8 characters. Passwords remain hidden with standard dots.</p>
    </div>
    <form class="auth-form" id="newPasswordForm">
      ${passwordField("password", "New password")}
      ${passwordField("confirmPassword", "Confirm new password")}
      <button class="auth-submit-button" type="submit">Update password</button>
      <button class="text-button" type="button" id="cancelRecovery">Cancel and sign out</button>
    </form>
  `;
}

function renderConfigurationError() {
  return `
    <div class="auth-copy">
      <h1 id="authTitle">Sign-in configuration needed</h1>
      <p>The PantryCents server is running, but its public browser authentication settings are incomplete.</p>
    </div>
  `;
}

function googleButton(label = "Sign in with Google") {
  if (!state.config?.google_sign_in_enabled) return "";
  return `
    <button class="auth-provider-button" id="googleSignInButton" type="button">
      <span class="google-mark" aria-hidden="true">G</span>
      <span>${label}</span>
    </button>
  `;
}

function googleDivider() {
  return state.config?.google_sign_in_enabled ? `<div class="auth-divider"><span>or use email</span></div>` : "";
}

function emailField(value = "") {
  return `
    <label>
      Email
      <input name="email" type="email" autocomplete="email" maxlength="${inputLimits.email}" value="${escapeAttribute(value)}" required>
    </label>
  `;
}

function passwordField(name, label, placeholder = "") {
  const inputID = `auth-${state.authMode}-${name}`;
  const autocomplete = state.authMode === "sign-in" && name === "password"
    ? "current-password"
    : "new-password";
  return `
    <div class="auth-field">
      <label for="${inputID}">${label}</label>
      <span class="password-field">
        <input id="${inputID}" name="${name}" type="password" autocomplete="${autocomplete}" minlength="8" maxlength="${inputLimits.password}" placeholder="${escapeAttribute(placeholder)}" required>
        <button class="password-toggle" type="button" data-toggle-password="${name}" title="Show password" aria-label="Show password">
          <i data-lucide="eye"></i>
        </button>
      </span>
    </div>
  `;
}

function bindAuthEvents() {
  els.authContent.querySelectorAll("[data-auth-mode]").forEach((button) => {
    button.addEventListener("click", () => {
      state.authMode = button.dataset.authMode;
      renderAuth();
    });
  });
  els.authContent.querySelectorAll("[data-toggle-password]").forEach((button) => {
    button.addEventListener("click", () => togglePassword(button));
  });
  els.authContent.querySelector("#googleSignInButton")?.addEventListener("click", signInWithGoogle);
  els.authContent.querySelector("#signInForm")?.addEventListener("submit", signInWithEmail);
  els.authContent.querySelector("#signUpForm")?.addEventListener("submit", signUpWithEmail);
  els.authContent.querySelector("#verifySignupForm")?.addEventListener("submit", verifySignupCode);
  els.authContent.querySelector("#recoveryRequestForm")?.addEventListener("submit", requestRecoveryCode);
  els.authContent.querySelector("#recoveryCodeForm")?.addEventListener("submit", verifyRecoveryCode);
  els.authContent.querySelector("#newPasswordForm")?.addEventListener("submit", updatePassword);
  els.authContent.querySelector("#cancelRecovery")?.addEventListener("click", async () => {
    await runAuthAction(async () => {
      const { error } = await state.supabase.auth.signOut({scope: "local"});
      if (error) throw error;
      state.recoveryInProgress = false;
      state.pendingEmail = "";
      state.authMode = "sign-in";
      resetAppState();
      showAuthGate();
    });
  });
  els.authContent.querySelector("#resendSignupButton")?.addEventListener("click", resendSignupCode);
  els.authContent.querySelector("#resendRecoveryButton")?.addEventListener("click", resendRecoveryCode);
}

function togglePassword(button) {
  const input = els.authContent.querySelector(`input[name="${button.dataset.togglePassword}"]`);
  if (!input) return;
  const isHidden = input.type === "password";
  input.type = isHidden ? "text" : "password";
  button.title = isHidden ? "Hide password" : "Show password";
  button.setAttribute("aria-label", button.title);
  button.innerHTML = `<i data-lucide="${isHidden ? "eye-off" : "eye"}"></i>`;
  refreshIcons();
  input.focus();
}

async function signInWithGoogle() {
  await runAuthAction(async () => {
    const { error } = await state.supabase.auth.signInWithOAuth({
      provider: "google",
      options: { redirectTo: `${window.location.origin}${window.location.pathname}` },
    });
    if (error) throw error;
  });
}

async function signInWithEmail(event) {
  event.preventDefault();
  const form = new FormData(event.currentTarget);
  const email = normalizeEmail(form.get("email"));
  const password = String(form.get("password") || "");
  if (!isValidEmail(email)) return showAuthMessage("Enter a valid email address.");
  if (!isValidPassword(password)) return showAuthMessage("Use a password with 8 to 256 characters.");
  state.pendingEmail = email;
  await runAuthAction(async () => {
    const { error } = await state.supabase.auth.signInWithPassword({ email, password });
    if (error) {
      if (error.message?.toLowerCase().includes("email not confirmed")) {
        state.authMode = "verify-signup";
        renderAuth();
      }
      throw error;
    }
  });
}

async function signUpWithEmail(event) {
  event.preventDefault();
  const form = new FormData(event.currentTarget);
  const email = normalizeEmail(form.get("email"));
  const password = String(form.get("password") || "");
  const confirmation = String(form.get("confirmPassword") || "");
  if (!isValidEmail(email)) return showAuthMessage("Enter a valid email address.");
  if (!isValidPassword(password)) return showAuthMessage("Use a password with 8 to 256 characters.");
  if (password !== confirmation) return showAuthMessage("The passwords do not match.");
  state.pendingEmail = email;

  await runAuthAction(async () => {
    const { data, error } = await state.supabase.auth.signUp({
      email,
      password,
      options: { emailRedirectTo: `${window.location.origin}${window.location.pathname}` },
    });
    if (error) throw error;
    if (data.session) {
      await openApp(data.session);
      return;
    }
    state.authMode = "verify-signup";
    renderAuth();
    showAuthMessage("Verification code sent.", true);
  });
}

async function verifySignupCode(event) {
  event.preventDefault();
  const code = cleanCode(new FormData(event.currentTarget).get("code"));
  if (code.length !== 8) return showAuthMessage("Enter the 8-digit verification code.");
  await runAuthAction(async () => {
    const { data, error } = await state.supabase.auth.verifyOtp({
      email: state.pendingEmail,
      token: code,
      type: "signup",
    });
    if (error) throw error;
    if (!data.session) throw new Error("Email verification succeeded, but no session was returned.");
    await openApp(data.session);
  });
}

async function resendSignupCode() {
  await runAuthAction(async () => {
    const { error } = await state.supabase.auth.resend({ type: "signup", email: state.pendingEmail });
    if (error) throw error;
    showAuthMessage("A new verification code was sent.", true);
  });
}

async function requestRecoveryCode(event) {
  event.preventDefault();
  state.pendingEmail = normalizeEmail(new FormData(event.currentTarget).get("email"));
  if (!isValidEmail(state.pendingEmail)) return showAuthMessage("Enter a valid email address.");
  await runAuthAction(async () => {
    const { error } = await state.supabase.auth.resetPasswordForEmail(state.pendingEmail);
    if (error) throw error;
    state.authMode = "recovery-code";
    renderAuth();
    showAuthMessage("Password reset code sent.", true);
  });
}

async function resendRecoveryCode() {
  await runAuthAction(async () => {
    const { error } = await state.supabase.auth.resetPasswordForEmail(state.pendingEmail);
    if (error) throw error;
    showAuthMessage("A new password reset code was sent.", true);
  });
}

async function verifyRecoveryCode(event) {
  event.preventDefault();
  const code = cleanCode(new FormData(event.currentTarget).get("code"));
  if (code.length !== 8) return showAuthMessage("Enter the 8-digit password reset code.");
  state.recoveryInProgress = true;
  await runAuthAction(async () => {
    const { data, error } = await state.supabase.auth.verifyOtp({
      email: state.pendingEmail,
      token: code,
      type: "recovery",
    });
    if (error) throw error;
    if (!data.session) throw new Error("The password reset session was not returned.");
    state.session = data.session;
    state.authMode = "new-password";
    renderAuth();
  }, () => { state.recoveryInProgress = false; });
}

async function updatePassword(event) {
  event.preventDefault();
  const form = new FormData(event.currentTarget);
  const password = String(form.get("password") || "");
  const confirmation = String(form.get("confirmPassword") || "");
  if (!isValidPassword(password)) return showAuthMessage("Use a password with 8 to 256 characters.");
  if (password !== confirmation) return showAuthMessage("The passwords do not match.");

  await runAuthAction(async () => {
    const { error } = await state.supabase.auth.updateUser({ password });
    if (error) throw error;
    state.recoveryInProgress = false;
    state.pendingEmail = "";
    const { data } = await state.supabase.auth.getSession();
    if (!data.session) throw new Error("Sign in with your new password.");
    await openApp(data.session);
  });
}

async function runAuthAction(action, onError) {
  if (state.authBusy) return;
  state.authBusy = true;
  setAuthBusy(true);
  clearAuthMessage();
  try {
    await action();
  } catch (error) {
    onError?.();
    showAuthMessage(formatError(error));
  } finally {
    state.authBusy = false;
    setAuthBusy(false);
  }
}

function setAuthBusy(isBusy) {
  els.authContent.querySelectorAll("button, input").forEach((element) => {
    element.disabled = isBusy;
  });
}

function showAuthMessage(message, success = false) {
  els.authStatus.textContent = message;
  els.authStatus.classList.toggle("success", success);
  els.authStatus.classList.remove("hidden");
}

function clearAuthMessage() {
  els.authStatus.textContent = "";
  els.authStatus.className = "auth-status hidden";
}

async function openApp(session) {
  if (!session?.user || state.appLoadingUserID === session.user.id) return;
  state.appLoadingUserID = session.user.id;
  state.session = session;
  state.authMode = "sign-in";
  els.authGate.classList.remove("hidden");
  els.appView.classList.add("hidden");
  els.authContent.innerHTML = `
    <div class="auth-loading">
      <span class="spinner" aria-hidden="true"></span>
      <p>Loading your grocery list</p>
    </div>
  `;
  clearAuthMessage();

  try {
    const bootstrap = await getJson("/api/bootstrap");
    if (state.session?.user?.id !== session.user.id) return;
    state.activeUserID = session.user.id;
    state.stores = bootstrap.settings.stores || [];
    const preferences = loadPreferences();
    state.selectedStores = Array.isArray(preferences.stores)
      ? preferences.stores.filter((store) => state.stores.includes(store))
      : [];
    if (!state.selectedStores.length) state.selectedStores = [...state.stores];
    els.zipInput.value = cleanZipInput(preferences.zip || "");
    els.accountEmail.textContent = session.user.email || "PantryCents account";
    els.catalogStatus.textContent = `${bootstrap.catalog.rows} catalog offers`;
    renderStoreToggles();
    await loadCloudList();
    renderChecklist();
    els.authGate.classList.add("hidden");
    els.appView.classList.remove("hidden");
    refreshIcons();
    await analyze();
  } catch (error) {
    state.activeUserID = session.user.id;
    els.accountEmail.textContent = session.user.email || "PantryCents account";
    els.authGate.classList.add("hidden");
    els.appView.classList.remove("hidden");
    setSyncStatus(formatError(error), "error", "cloud-alert");
    renderChecklist();
    renderEmptyAnalysis();
    showToast(formatError(error));
    refreshIcons();
  } finally {
    state.appLoadingUserID = null;
  }
}

async function loadCloudList() {
  if (!state.session?.user) throw new Error("Sign in before loading a grocery list.");
  setSyncStatus("Loading", "syncing", "cloud-download");
  const userID = state.session.user.id;
  const { data: lists, error: listError } = await state.supabase
    .from("grocery_lists")
    .select("id,name,updated_at")
    .eq("owner_id", userID)
    .is("household_id", null)
    .eq("status", "active")
    .order("updated_at", { ascending: false })
    .limit(1);
  if (listError) throw listError;

  let list = lists?.[0];
  if (!list) {
    const { data: created, error: createError } = await state.supabase
      .from("grocery_lists")
      .insert({ owner_id: userID, name: "Grocery List" })
      .select("id,name,updated_at")
      .single();
    if (createError) throw createError;
    list = created;
  }

  const { data: items, error: itemsError } = await state.supabase
    .from("grocery_list_items")
    .select("id,item_text,checked,sort_order")
    .eq("grocery_list_id", list.id)
    .order("sort_order", { ascending: true });
  if (itemsError) throw itemsError;
  if (state.session?.user?.id !== userID) return;

  state.activeListID = list.id;
  state.entries = (items || [])
    .slice(0, inputLimits.groceryListItems)
    .map((item) => ({
      id: String(item.id || ""),
      text: cleanItemText(item.item_text),
      checked: Boolean(item.checked),
    }))
    .filter((item) => item.id && item.text);
  state.editingItemID = null;
  setSyncStatus("Synced", "", "cloud-check");
}

async function reloadCloudList() {
  try {
    await flushCloudSave();
    await loadCloudList();
    renderChecklist();
    await analyze();
    showToast("Cloud list reloaded.");
  } catch (error) {
    setSyncStatus("Sync error", "error", "cloud-alert");
    showToast(formatError(error));
  }
}

function addItem(event) {
  event.preventDefault();
  const text = cleanItemText(els.addItemInput.value);
  if (!text) return;
  if (state.entries.length >= inputLimits.groceryListItems) {
    showToast(`A grocery list can contain up to ${inputLimits.groceryListItems} items.`);
    return;
  }
  state.entries.push({ id: createID(), text, checked: false });
  els.addItemInput.value = "";
  entriesChanged();
  els.addItemInput.focus();
}

function handleChecklistClick(event) {
  const button = event.target.closest("button[data-action]");
  if (!button) return;
  const { action, id } = button.dataset;
  const index = state.entries.findIndex((entry) => entry.id === id);
  if (index < 0) return;

  if (action === "toggle") {
    state.entries[index].checked = !state.entries[index].checked;
    state.editingItemID = null;
    entriesChanged();
  } else if (action === "edit") {
    state.editingItemID = id;
    renderChecklist();
    window.setTimeout(() => els.checklist.querySelector(".edit-item-form input")?.focus(), 0);
  } else if (action === "delete") {
    state.entries.splice(index, 1);
    entriesChanged();
  } else if (action === "cancel-edit") {
    state.editingItemID = null;
    renderChecklist();
  }
}

function handleChecklistSubmit(event) {
  const form = event.target.closest(".edit-item-form");
  if (!form) return;
  event.preventDefault();
  const index = state.entries.findIndex((entry) => entry.id === form.dataset.id);
  if (index < 0) return;
  const text = cleanItemText(new FormData(form).get("itemText"));
  if (!text) return;
  state.entries[index].text = text;
  state.editingItemID = null;
  entriesChanged();
}

function clearCheckedItems() {
  const checkedCount = state.entries.filter((entry) => entry.checked).length;
  if (!checkedCount) return;
  state.entries = state.entries.filter((entry) => !entry.checked);
  state.editingItemID = null;
  entriesChanged();
}

function entriesChanged() {
  renderChecklist();
  queueCloudSave();
  scheduleAnalysis();
}

function renderChecklist() {
  const needed = state.entries.filter((entry) => !entry.checked);
  const checked = state.entries.filter((entry) => entry.checked);
  els.listCount.textContent = `${state.entries.length} ${state.entries.length === 1 ? "item" : "items"}`;
  els.listCounts.innerHTML = `
    <span class="count-chip"><span class="count-dot"></span>${needed.length} need</span>
    <span class="count-chip checked"><span class="count-dot"></span>${checked.length} checked</span>
  `;
  els.clearCheckedButton.classList.toggle("hidden", checked.length === 0);

  if (!state.entries.length) {
    els.checklist.innerHTML = `
      <div class="empty-list">
        <i data-lucide="shopping-basket"></i>
        <p>Your grocery list is empty.</p>
      </div>
    `;
  } else {
    els.checklist.innerHTML = [
      renderChecklistSection("Need", needed),
      renderChecklistSection("Checked", checked),
    ].filter(Boolean).join("");
  }
  refreshIcons();
}

function renderChecklistSection(title, entries) {
  if (!entries.length) return "";
  return `
    <section class="checklist-section">
      <div class="checklist-section-heading"><span>${title}</span><span>${entries.length}</span></div>
      <div class="checklist-items">
        ${entries.map(renderChecklistRow).join("")}
      </div>
    </section>
  `;
}

function renderChecklistRow(entry) {
  if (state.editingItemID === entry.id) {
    return `
      <div class="checklist-row edit-row">
        <form class="edit-item-form" data-id="${escapeAttribute(entry.id)}">
          <input name="itemText" maxlength="200" value="${escapeAttribute(entry.text)}" aria-label="Edit grocery item" required>
          <button class="primary-icon-button" type="submit" title="Save item" aria-label="Save item"><i data-lucide="check"></i></button>
          <button class="row-action" type="button" data-action="cancel-edit" data-id="${escapeAttribute(entry.id)}" title="Cancel editing" aria-label="Cancel editing"><i data-lucide="x"></i></button>
        </form>
      </div>
    `;
  }
  return `
    <div class="checklist-row ${entry.checked ? "checked" : ""}">
      <button class="check-button" type="button" data-action="toggle" data-id="${escapeAttribute(entry.id)}" title="${entry.checked ? "Mark as needed" : "Mark as checked"}" aria-label="${entry.checked ? "Mark as needed" : "Mark as checked"}">
        <i data-lucide="${entry.checked ? "circle-check-big" : "circle"}"></i>
      </button>
      <span class="item-text">${escapeHtml(entry.text)}</span>
      <span class="row-actions">
        <button class="row-action" type="button" data-action="edit" data-id="${escapeAttribute(entry.id)}" title="Edit item" aria-label="Edit ${escapeAttribute(entry.text)}"><i data-lucide="pencil"></i></button>
        <button class="row-action danger" type="button" data-action="delete" data-id="${escapeAttribute(entry.id)}" title="Delete item" aria-label="Delete ${escapeAttribute(entry.text)}"><i data-lucide="trash-2"></i></button>
      </span>
    </div>
  `;
}

function queueCloudSave() {
  if (!state.activeListID || !state.session?.user) return;
  state.saveRevision += 1;
  state.saveQueued = true;
  setSyncStatus("Saving", "syncing", "cloud-upload");
  window.clearTimeout(state.saveTimer);
  state.saveTimer = window.setTimeout(flushCloudSave, 450);
}

async function flushCloudSave() {
  window.clearTimeout(state.saveTimer);
  if (!state.saveQueued || !state.activeListID || !state.session?.user) return;
  if (state.saveInFlight) return;
  state.saveInFlight = true;

  try {
    do {
      state.saveQueued = false;
      const revision = state.saveRevision;
      const items = state.entries.map((entry, index) => ({
        id: entry.id,
        item_text: entry.text,
        checked: entry.checked,
        sort_order: index,
      }));
      const { error } = await state.supabase.rpc("replace_grocery_list_items", {
        p_grocery_list_id: state.activeListID,
        p_items: items,
      });
      if (error) throw error;
      if (revision !== state.saveRevision) state.saveQueued = true;
    } while (state.saveQueued);
    setSyncStatus("Synced", "", "cloud-check");
  } catch (error) {
    state.saveQueued = true;
    setSyncStatus("Sync error", "error", "cloud-alert");
    showToast(formatError(error));
  } finally {
    state.saveInFlight = false;
  }
}

function setSyncStatus(label, className, icon) {
  els.syncStatus.className = `sync-status ${className}`.trim();
  els.syncStatus.innerHTML = `<i data-lucide="${icon}"></i><span>${escapeHtml(label)}</span>`;
  refreshIcons();
}

function renderStoreToggles() {
  els.storeToggles.innerHTML = state.stores.map((store) => `
    <label class="toggle">
      <input type="checkbox" value="${escapeAttribute(store)}" ${state.selectedStores.includes(store) ? "checked" : ""}>
      <span class="store-swatch" style="background:${storeColors[store] || "#667069"}"></span>
      <span>${escapeHtml(store)}</span>
    </label>
  `).join("");
  updateStoreCount();
}

function updateStoreCount() {
  els.storeCount.textContent = `${state.selectedStores.length} selected`;
}

function scheduleAnalysis() {
  window.clearTimeout(state.analysisTimer);
  state.analysisTimer = window.setTimeout(analyze, 300);
}

async function analyze() {
  const activeEntries = state.entries.filter((entry) => !entry.checked);
  els.resultsStatus.textContent = `${activeEntries.length} unchecked`;
  const zip = els.zipInput.value.trim();
  if (!isValidZip(zip)) {
    els.updatedStatus.textContent = "Enter a valid ZIP code";
    els.zipInput.setCustomValidity("Enter a 5-digit ZIP code.");
    els.zipInput.reportValidity();
    return;
  }
  if (!state.selectedStores.length) {
    els.updatedStatus.textContent = "Select at least one store";
    renderEmptyAnalysis();
    return;
  }

  const revision = ++state.analysisRevision;
  els.updatedStatus.textContent = "Comparing";
  els.analyzeButton.disabled = true;
  try {
    const analysis = await postJson("/api/analyze", {
      text: activeEntries.map((entry) => entry.text).join("\n"),
      stores: state.selectedStores,
      zip,
    });
    if (revision !== state.analysisRevision) return;
    renderAnalysis(analysis);
    els.updatedStatus.textContent = "Updated just now";
  } catch (error) {
    if (revision !== state.analysisRevision) return;
    els.updatedStatus.textContent = "Comparison unavailable";
    showToast(formatError(error));
  } finally {
    if (revision === state.analysisRevision) els.analyzeButton.disabled = false;
  }
}

function renderAnalysis(analysis) {
  const total = analysis.matched_count ? money.format(analysis.split_total) : "—";
  const partial = analysis.matched_count && analysis.matched_count < analysis.item_count;
  els.splitTotal.textContent = (analysis.demo_prices ? "Demo · " : "") + (partial ? "Partial · " : "") + total;
  if (analysis.demo_prices) els.catalogStatus.textContent = "Demo only · Sample prices";
  els.matchedCount.textContent = `${analysis.matched_count} / ${analysis.item_count}`;
  els.avgServing.textContent = analysis.average_price_per_serving == null
    ? "n/a"
    : money.format(analysis.average_price_per_serving);
  const single = analysis.cheapest_single_store;
  els.singleStore.textContent = single ? `${money.format(single.total)} ${single.store}` : "n/a";
  els.itemsBody.innerHTML = analysis.items.length
    ? analysis.items.map(renderItemRow).join("")
    : `<tr class="empty-results"><td colspan="8">Add an unchecked item to compare prices.</td></tr>`;
  els.storePlans.innerHTML = analysis.item_count
    ? analysis.store_totals.map(renderStorePlan).join("")
    : "";
  renderMissing(analysis.missing || []);
  refreshIcons();
}

function renderEmptyAnalysis() {
  renderAnalysis({
    split_total: 0,
    matched_count: 0,
    item_count: 0,
    average_price_per_serving: null,
    cheapest_single_store: null,
    items: [],
    store_totals: [],
    missing: [],
  });
}

function renderItemRow(item) {
  const offer = item.best_offer;
  if (!offer) {
    return `
      <tr>
        <td><strong>${escapeHtml(item.name)}</strong></td>
        <td>${escapeHtml(item.quantity_label)}</td>
        <td colspan="6" class="muted">No catalog match</td>
      </tr>
    `;
  }
  return `
    <tr>
      <td><strong>${escapeHtml(item.name)}</strong></td>
      <td>${escapeHtml(item.quantity_label)}</td>
      <td>${storePill(offer.store)}</td>
      <td>${escapeHtml(offer.product)}</td>
      <td>${purchaseLink(offer)}</td>
      <td>
        ${escapeHtml(offer.package_desc)}
        ${offer.package_count > 1 ? `<div class="muted">${offer.package_count} packages</div>` : ""}
      </td>
      <td class="price">${money.format(offer.total_price)}</td>
      <td>${offer.price_per_serving == null ? "n/a" : money.format(offer.price_per_serving)}</td>
    </tr>
  `;
}

function renderStorePlan(plan) {
  const missingLabel = plan.missing_count ? `${plan.missing_count} missing` : `${plan.matched_count} matched`;
  const items = plan.items.slice(0, 6).map((item) => `
    <div class="store-item">
      <span>${escapeHtml(item.item)}</span>
      <strong>${money.format(item.total_price)}</strong>
    </div>
  `).join("");
  return `
    <article class="store-plan">
      <header>
        <div>
          <h3>${storePill(plan.store)}</h3>
          <p class="muted">${missingLabel}</p>
        </div>
        <div class="store-total">${money.format(plan.total)}</div>
      </header>
      <div class="store-items">${items || `<span class="muted">No matches</span>`}</div>
    </article>
  `;
}

function renderMissing(missing) {
  els.missingPanel.classList.toggle("hidden", missing.length === 0);
  els.missingCount.textContent = `${missing.length} ${missing.length === 1 ? "item" : "items"}`;
  els.missingList.innerHTML = missing.map((item) => `<span class="missing-chip">${escapeHtml(item.name)}</span>`).join("");
}

function storePill(store) {
  return `
    <span class="store-pill">
      <span class="store-dot" style="background:${storeColors[store] || "#667069"}"></span>
      ${escapeHtml(store)}
    </span>
  `;
}

function purchaseLink(offer) {
  if (!offer.purchase_url) return `<span class="muted">n/a</span>`;
  const label = offer.purchase_link_type === "affiliate" ? "Shop" : "View";
  const title = offer.purchase_link_type === "affiliate" ? "Affiliate store link" : "Store product link";
  return `
    <a class="shop-link" href="${escapeAttribute(offer.purchase_url)}" target="_blank" rel="noreferrer" title="${title}">
      <i data-lucide="external-link"></i>
      <span>${label}</span>
    </a>
  `;
}

function bindAccountSettings() {
  const dialog = document.querySelector("#accountDialog");
  const form = document.querySelector("#changePassword");
  const feedback = document.querySelector("#accountFeedback");
  const remove = document.querySelector("#deleteAccount");
  document.querySelector("#manageAccount").onclick = () => {
    document.querySelector("#manageEmail").textContent = state.session?.user.email || "";
    feedback.textContent = "";
    dialog.showModal();
  };
  document.querySelector("#closeAccount").onclick = () => dialog.close();
  dialog.onclose = () => form.reset();
  form.onsubmit = async event => {
    event.preventDefault();
    const password = form.elements[0].value;
    if (password !== form.elements[1].value) {
      feedback.textContent = "Passwords must match.";
      return;
    }
    const { error } = await state.supabase.auth.updateUser({ password });
    feedback.textContent = error ? error.message : "Password updated.";
    if (!error) form.reset();
  };
  remove.onclick = async () => {
    if (!window.confirm("Permanently delete your account and all lists you own, including shared lists? This cannot be undone.")) return;
    remove.disabled = true;
    try {
      const { error } = await state.supabase.functions.invoke("delete-account", {body: {confirm:"DELETE"}});
      if (error) {
        feedback.textContent = "Deletion failed. Sign out and sign back in, then retry within 10 minutes.";
        return;
      }
      dialog.close();
      resetAppState();
      await state.supabase.auth.signOut({scope:"local"});
      showAuthGate();
    } finally {
      remove.disabled = false;
    }
  };
}

async function signOut() {
  els.signOutButton.disabled = true;
  try {
    await flushCloudSave();
    const { error } = await state.supabase.auth.signOut();
    if (error) throw error;
    resetAppState();
    showAuthGate();
  } catch (error) {
    showToast(formatError(error));
  } finally {
    els.signOutButton.disabled = false;
  }
}

function resetAppState() {
  document.querySelector("#accountDialog")?.close();
  state.session = null;
  state.activeUserID = null;
  state.activeListID = null;
  state.entries = [];
  state.editingItemID = null;
  state.saveQueued = false;
  state.saveRevision = 0;
  window.clearTimeout(state.saveTimer);
  renderChecklist();
  renderEmptyAnalysis();
}

function loadPreferences() {
  try {
    return JSON.parse(window.localStorage.getItem(preferencesKey) || "{}") || {};
  } catch {
    return {};
  }
}

function savePreferences() {
  window.localStorage.setItem(preferencesKey, JSON.stringify({
    stores: state.selectedStores,
    zip: els.zipInput.value.trim(),
  }));
}

async function getJson(url) {
  const response = await fetch(url, { headers: apiHeaders({ Accept: "application/json" }) });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(payload.error || `GET ${url} failed`);
  return payload;
}

async function postJson(url, payload) {
  const response = await fetch(url, {
    method: "POST",
    headers: apiHeaders({ "Content-Type": "application/json", Accept: "application/json" }),
    body: JSON.stringify(payload),
  });
  const body = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(body.error || `POST ${url} failed`);
  return body;
}

function apiHeaders(headers = {}) {
  const accessToken = String(state.session?.access_token || "").trim();
  return accessToken
    ? { ...headers, Authorization: `Bearer ${accessToken}` }
    : headers;
}

function showToast(message) {
  window.clearTimeout(state.toastTimer);
  els.toast.textContent = message;
  els.toast.classList.remove("hidden");
  state.toastTimer = window.setTimeout(() => els.toast.classList.add("hidden"), 4500);
}

function formatError(error) {
  const message = String(error?.message || error || "Something went wrong.");
  const lowered = message.toLowerCase();
  if (lowered.includes("invalid login credentials")) return "The email or password is incorrect.";
  if (lowered.includes("email not confirmed")) return "Confirm your email before signing in.";
  if (lowered.includes("user already registered")) return "An account already exists for this email.";
  if (lowered.includes("rate limit")) return "Too many attempts. Wait a moment and try again.";
  if (lowered.includes("token has expired") || lowered.includes("otp_expired")) return "That code has expired. Request a new one.";
  return message;
}

function normalizeEmail(value) {
  return String(value || "").trim().toLowerCase();
}

function isValidEmail(value) {
  const email = normalizeEmail(value);
  if (!email || email.length > inputLimits.email || /[\s\u0000-\u001f\u007f]/.test(email)) return false;
  const parts = email.split("@");
  if (parts.length !== 2 || !parts[0] || parts[0].length > 64) return false;
  const localPart = parts[0];
  if (!/^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+$/.test(localPart)) return false;
  if (localPart.startsWith(".") || localPart.endsWith(".") || localPart.includes("..")) return false;
  const domain = parts[1];
  const labels = domain.split(".");
  return labels.length >= 2 && labels.every((label) => (
    label.length <= 63 && /^[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?$/.test(label)
  ));
}

function isValidPassword(value) {
  const length = String(value || "").length;
  return length >= 8 && length <= inputLimits.password;
}

function cleanCode(value) {
  return String(value || "").replace(/[^0-9]/g, "").slice(0, inputLimits.verificationCode);
}

function cleanItemText(value) {
  return String(value || "")
    .replace(/[\u0000-\u001f\u007f-\u009f]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, inputLimits.groceryItem);
}

function cleanZipInput(value) {
  const digits = String(value || "").replace(/[^0-9]/g, "").slice(0, 9);
  return digits.length > 5 ? `${digits.slice(0, 5)}-${digits.slice(5)}` : digits;
}

function isValidZip(value) {
  const zip = String(value || "").trim();
  return !zip || /^[0-9]{5}(?:-[0-9]{4})?$/.test(zip);
}

function createID() {
  if (window.crypto?.randomUUID) return window.crypto.randomUUID();
  return "10000000-1000-4000-8000-100000000000".replace(/[018]/g, (character) => (
    Number(character) ^ (window.crypto.getRandomValues(new Uint8Array(1))[0] & (15 >> (Number(character) / 4)))
  ).toString(16));
}

function escapeHtml(value) {
  return String(value ?? "")
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

function escapeAttribute(value) {
  return escapeHtml(value).replaceAll("`", "&#096;");
}

function refreshIcons() {
  if (window.lucide) window.lucide.createIcons();
}

init();
