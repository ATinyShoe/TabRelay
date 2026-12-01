"use strict";

const byId = id => document.getElementById(id);
const labels = Array.from(document.querySelectorAll("[data-label]"), node => ({
  node, key: node.textContent.trim()
}));
const optionInputs = Array.from(document.querySelectorAll("input[data-option]"));
function native(action, value, key) {
  const message = {action};
  if (value !== undefined) message.value = value;
  if (key !== undefined) message.key = key;
  window.webkit.messageHandlers.settings.postMessage(message);
}
let current;
let deviceChoices = "";

function localizeSettings(strings, language) {
  document.documentElement.lang = language;
  for (const {node, key} of labels) node.textContent = strings[key] || key;
}

function applySettings(state) {
  current = state;
  const choices = JSON.stringify(state.devices);
  if (choices !== deviceChoices) {
    byId("device").replaceChildren(...state.devices.map(({name, address}) => new Option(name, address)));
    deviceChoices = choices;
  }
  byId("device").value = state.selected;
  for (const button of document.querySelectorAll("[data-language]")) {
    button.setAttribute("aria-pressed", String(button.dataset.language === state.language));
  }
  byId("status").textContent = state.status;
  byId("disconnect").hidden = !state.ready;
  byId("pair").hidden = !state.paired;
  document.querySelector(".device-path").dataset.link = state.ready ? "ready" : state.pending ? "pending" : "idle";
  document.querySelector(".connection-status").dataset.link = document.querySelector(".device-path").dataset.link;
  byId("primary").textContent = state.primary;
  byId("primary").disabled = false;
  const record = byId("record");
  if (record.dataset.shortcut !== state.shortcut || record.classList.contains("recording") !== state.recording) {
    record.dataset.shortcut = state.shortcut;
    const parts = state.recording ? null : state.shortcut.match(/^([⌃⌥⇧⌘]+)(.+)$/u);
    if (parts) {
      record.replaceChildren(...[...parts[1], parts[2]].map(part => {
        const cap = document.createElement("kbd");
        cap.textContent = part;
        return cap;
      }));
    } else record.textContent = state.shortcut;
  }
  byId("record").classList.toggle("recording", state.recording);
  byId("shortcut-hint").textContent = state.hint;
  byId("shortcut-hint").classList.toggle("warning", state.shortcutError);
  byId("route").textContent = state.route;
  for (const input of optionInputs) input.checked = state.options[input.dataset.option];
  for (const choice of document.getElementsByName("twoFingerBack")) choice.checked = choice.value === state.twoFingerBack;
  byId("double-help").hidden = state.twoFingerBack !== "double";
  byId("smooth").checked = state.smooth;
  byId("legacy").checked = state.legacy;
  byId("sensitivity").value = state.sensitivity;
  byId("sensitivity").disabled = !state.options.TrackpadContacts;
  byId("intervals").disabled = !state.options.RawMouseMovement;
  for (const key of ["normal", "fast"]) {
    if (document.activeElement !== byId(key)) byId(key).value = state[key];
  }
}

document.addEventListener("click", event => {
  const button = event.target.closest("button");
  if (!button) return;
  if (button.dataset.language) {
    native("language", button.dataset.language);
  } else if (button.dataset.page) {
    const page = byId(button.dataset.page);
    if (!page.hidden) return;
    document.querySelector("nav [aria-current]").removeAttribute("aria-current");
    button.setAttribute("aria-current", "page");
    for (const section of document.querySelectorAll("main section")) section.hidden = section !== page;
    document.querySelector(".scroll").scrollTop = 0;
    page.querySelector("h1").focus({preventScroll: true});
    if (current?.recording) native("cancelRecording");
  } else if (button.dataset.action) {
    native(button.dataset.action);
  }
});

document.addEventListener("change", ({target}) => {
  if (target.dataset.option) native("option", target.checked, target.dataset.option);
  else if (target.name === "twoFingerBack") {
    byId("double-help").hidden = target.value !== "double";
    native("twoFingerBack", target.value);
  } else if (["device", "sensitivity"].includes(target.id)) native(target.id, target.value);
  else if (["smooth", "legacy"].includes(target.id)) native(target.id, target.checked);
});

// Persist each valid edit so a global switch shortcut can take effect while the field has focus.
for (const key of ["normal", "fast"]) {
  const field = byId(key);
  field.addEventListener("input", () => {
    const valid = /^\d+$/.test(field.value) && field.validity.valid;
    field.setAttribute("aria-invalid", String(!valid));
    byId("interval-error").hidden = valid;
    if (valid) native("interval", field.value, key);
  });
  field.addEventListener("blur", () => {
    if (current && field.getAttribute("aria-invalid") === "true") field.value = current[key];
    field.removeAttribute("aria-invalid");
    byId("interval-error").hidden = true;
  });
}

native("ready", [...new Set(labels.map(label => label.key))]);
