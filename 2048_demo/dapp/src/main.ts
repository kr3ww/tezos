import App from "./App.svelte";

// Deployment configuration served next to the app (written by the tezt-cloud
// scenario). URL query parameters take precedence over it, and the hardcoded
// defaults remain the final fallback.
const boot = async () => {
	try {
		const response = await fetch("/config.json");
		if (response.ok) {
			(window as any).__DEMO_CONFIG__ = await response.json();
		}
	} catch {
		/* no deployment configuration: defaults apply */
	}
	new App({
		target: document.body,
		props: { dimension: 4, title: "2048" },
	});
};

boot();
