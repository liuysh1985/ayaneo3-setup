import {
  ButtonItem,
  PanelSection,
  PanelSectionRow,
  Spinner,
} from "@decky/ui";
import { callable, definePlugin } from "@decky/api";
import { useState } from "react";
import { FaCog } from "react-icons/fa";

// Everything the backend reports about the handheld it is running on.
// Keep this in sync with `Plugin.get_status` in main.py.
interface BackendStatus {
  hostname: string;
  kernel: string;
  user: string;
  root: boolean;
}

// Calls the python function "get_status", which takes no arguments and
// returns a BackendStatus. The first type argument is for the arguments,
// the second one is for the return value.
const getBackendStatus = callable<[], BackendStatus>("get_status");

function Content() {
  const [status, setStatus] = useState<BackendStatus | undefined>();
  const [failed, setFailed] = useState<boolean>(false);

  const refresh = async () => {
    setFailed(false);
    try {
      setStatus(await getBackendStatus());
    } catch (e) {
      console.error("system-management: get_status failed", e);
      setFailed(true);
    }
  };

  return (
    <PanelSection title="Backend">
      <PanelSectionRow>
        <ButtonItem layout="below" onClick={refresh}>
          {status ? "Refresh" : "Check backend connection"}
        </ButtonItem>
      </PanelSectionRow>
      {failed ? (
        <PanelSectionRow>
          <span>Backend unreachable. Is the plugin loaded with the _root flag?</span>
        </PanelSectionRow>
      ) : status ? (
        <PanelSectionRow>
          <div style={{ fontSize: "small" }}>
            <div>{status.hostname} ({status.kernel})</div>
            <div>
              running as {status.user}
              {status.root ? " (root)" : ""}
            </div>
          </div>
        </PanelSectionRow>
      ) : (
        <PanelSectionRow>
          <div style={{ display: "flex", justifyContent: "center" }}>
            <Spinner />
          </div>
        </PanelSectionRow>
      )}
    </PanelSection>
  );
}

export default definePlugin(() => {
  console.log("system-management: frontend initializing");

  return {
    // The name shown in various decky menus
    name: "Ayaneo3 System Management",
    // The element displayed at the top of your plugin's menu
    titleView: <>"Ayaneo3 System Management"</>,
    // The content of your plugin's menu
    content: <Content />,
    // The icon displayed in the plugin list
    icon: <FaCog />,
    onDismount() {
      console.log("system-management: unloading");
    },
  };
});
