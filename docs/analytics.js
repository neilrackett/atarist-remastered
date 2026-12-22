// Copyright (C) 2026 Neil Rackett

if (location.protocol === "https:") {
	fetch("https://eu.i.posthog.com/i/v0/e/", {
		method: "POST",
		credentials: "omit",
		keepalive: true,
		body: JSON.stringify({
			api_key: "phc_xuJkZh6LrfRV4aNd4M8nSkLVkzQtHiQzUojtEgWbwz8T",
			event: "$pageview",
			distinct_id: "$posthog_cookieless",
			properties: {
				$cookieless_mode: true,
				$process_person_profile: false,
				$current_url: location.href,
				$host: location.host,
				$pathname: location.pathname,
				$referrer: document.referrer || "$direct",
				$referring_domain: document.referrer ? new URL(document.referrer).host : "$direct",
				$raw_user_agent: navigator.userAgent,
			},
		}),
	}).catch(() => {});
}
