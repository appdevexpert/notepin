/* ============================================================
 * SITE CONFIG — the only place analytics settings live.
 * POSTHOG_KEY: paste the PostHog project API key (starts with "phc_").
 * While it is the placeholder below, PostHog is never loaded.
 * ============================================================ */
var POSTHOG_KEY = "phc_uhNxVZMo9UD8KSG2GECUSnZ5pSJ5yEQg8QTJZYtesPge";
var POSTHOG_HOST = "https://us.i.posthog.com"; // PostHog US cloud
/* ============================================================ */

(function () {
  var dnt = navigator.doNotTrack === "1" || window.doNotTrack === "1" || navigator.msDoNotTrack === "1";
  var enabled = POSTHOG_KEY && POSTHOG_KEY !== "phc_REPLACE_ME" && !dnt;

  if (enabled) {
    // Standard posthog-js loader stub (loads /static/array.js from the PostHog assets host).
    !function(t,e){var o,n,p,r;e.__SV||(window.posthog=e,e._i=[],e.init=function(i,s,a){function g(t,e){var o=e.split(".");2==o.length&&(t=t[o[0]],e=o[1]),t[e]=function(){t.push([e].concat(Array.prototype.slice.call(arguments,0)))}}(p=t.createElement("script")).type="text/javascript",p.crossOrigin="anonymous",p.async=!0,p.src=s.api_host.replace(".i.posthog.com","-assets.i.posthog.com")+"/static/array.js",(r=t.getElementsByTagName("script")[0]).parentNode.insertBefore(p,r);var u=e;for(void 0!==a?u=e[a]=[]:a="posthog",u.people=u.people||[],u.toString=function(t){var e="posthog";return"posthog"!==a&&(e+="."+a),t||(e+=" (stub)"),e},u.people.toString=function(){return u.toString(1)+".people (stub)"},o="init capture register register_once register_for_session unregister unregister_for_session getFeatureFlag getFeatureFlagPayload isFeatureEnabled reloadFeatureFlags updateEarlyAccessFeatureEnrollment getEarlyAccessFeatures on onFeatureFlags onSessionId getSurveys getActiveMatchingSurveys renderSurvey canRenderSurvey getNextSurveyStep identify setPersonProperties group resetGroups setPersonPropertiesForFlags resetPersonPropertiesForFlags setGroupPropertiesForFlags resetGroupPropertiesForFlags reset get_distinct_id getGroups get_session_id get_session_replay_url alias set_config startSessionRecording stopSessionRecording sessionRecordingStarted captureException loadToolbar get_property getSessionProperty createPersonProfile opt_in_capturing opt_out_capturing has_opted_in_capturing has_opted_out_capturing clear_opt_in_out_capturing debug".split(" "),n=0;n<o.length;n++)g(u,o[n]);e._i.push([i,s,a])},e.__SV=1)}(document,window.posthog||[]);
    window.posthog.init(POSTHOG_KEY, {
      api_host: POSTHOG_HOST,
      person_profiles: "identified_only",
      capture_pageview: true,
      disable_session_recording: true,
      respect_dnt: true
    });
  }

  // Custom events: any element with data-track="event_name" [data-location="hero|price|nav"].
  document.addEventListener("click", function (e) {
    var el = e.target.closest && e.target.closest("[data-track]");
    if (!el || !enabled || !window.posthog) return;
    var props = {};
    if (el.dataset.location) props.location = el.dataset.location;
    window.posthog.capture(el.dataset.track, props);
  });
})();
