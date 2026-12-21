import {
  ButtonItem,
  PanelSection,
  PanelSectionRow,
  Field,
  staticClasses,
} from "@decky/ui";
import { callable, definePlugin, toaster } from "@decky/api";
import { useEffect, useState } from "react";
import { FaGamepad } from "react-icons/fa";

type Status = {
  addons_dir: string | null;
  flavor: string | null;
  installed: boolean;
  installed_tag: string | null;
  backup_tag: string | null;
  latest_tag: string | null;
  update_available: boolean;
  error: string | null;
};

type InstallResult = {
  ok: boolean;
  tag?: string;
  first_install?: boolean;
  restart_required?: boolean;
  error?: string;
};

const getStatus = callable<[], Status>("get_status");
const install = callable<[tag: string | null], InstallResult>("install");

function Content() {
  const [status, setStatus] = useState<Status | null>(null);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<string | null>(null);

  const refresh = async () => {
    setBusy(true);
    try {
      setStatus(await getStatus());
    } catch (e) {
      setMessage("Błąd: " + String(e));
    }
    setBusy(false);
  };

  useEffect(() => {
    refresh();
  }, []);

  const onInstall = async () => {
    setBusy(true);
    setMessage("Pobieram i instaluję…");
    const res = await install(null);
    if (res.ok) {
      const after = res.restart_required
        ? "Wyłącz i włącz grę ponownie."
        : "Wystarczy /reload w grze.";
      setMessage(`Zainstalowano ${res.tag}. ${after}`);
      toaster.toast({ title: "ConsolePort Edited", body: `${res.tag} zainstalowany. ${after}` });
    } else {
      setMessage("Nie udało się: " + (res.error ?? "nieznany błąd"));
    }
    await refresh();
    setBusy(false);
  };

  const installed = status?.installed
    ? status.installed_tag ?? "zainstalowany (nieznana wersja)"
    : "brak";

  let buttonLabel = "Sprawdzam…";
  if (status) {
    if (!status.installed) buttonLabel = "Zainstaluj";
    else if (status.update_available) buttonLabel = "Zaktualizuj";
    else buttonLabel = "Zainstaluj ponownie";
  }

  return (
    <PanelSection title="Console Port (edited by BukLasu)">
      <PanelSectionRow>
        <Field label="Zainstalowana" description={installed} />
      </PanelSectionRow>
      <PanelSectionRow>
        <Field
          label="Najnowsza"
          description={
            status?.latest_tag
              ? status.latest_tag + (status.update_available ? "  •  jest aktualizacja!" : "  •  masz najnowszą")
              : status?.error ?? "…"
          }
        />
      </PanelSectionRow>
      {status && !status.addons_dir && (
        <PanelSectionRow>
          <Field label="Uwaga" description="Nie znalazłem folderu AddOns World of Warcraft." />
        </PanelSectionRow>
      )}
      <PanelSectionRow>
        <ButtonItem
          layout="below"
          disabled={busy || !status || !status.addons_dir || !status.latest_tag}
          onClick={onInstall}
        >
          {buttonLabel}
        </ButtonItem>
      </PanelSectionRow>
      <PanelSectionRow>
        <ButtonItem layout="below" disabled={busy} onClick={refresh}>
          Sprawdź aktualizacje
        </ButtonItem>
      </PanelSectionRow>
      {message && (
        <PanelSectionRow>
          <Field description={message} />
        </PanelSectionRow>
      )}
      {status?.flavor && (
        <PanelSectionRow>
          <Field description={`Gra: ${status.flavor}`} />
        </PanelSectionRow>
      )}
    </PanelSection>
  );
}

export default definePlugin(() => ({
  name: "ConsolePort Edited",
  titleView: <div className={staticClasses.Title}>ConsolePort Edited</div>,
  content: <Content />,
  icon: <FaGamepad />,
  onDismount() {},
}));
