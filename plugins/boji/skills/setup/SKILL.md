---
name: setup
description: Connect Boji and check whether the current account can access its workout list when the user explicitly asks to set up Boji.
---

Respond in the user's language. Use only the Boji plugin tools in this setup.

1. Use the built-in account connection flow for Boji. If sign-in is required, ask the user to finish it on getboji.com. Do not ask for passwords, email codes, invite URLs or tokens in chat.
2. After consent, call list_workouts once. If a list is returned, including an empty list, confirm that Boji is connected. Do not include workout details unless requested.
3. If the user canceled, access was denied, or a tool is unavailable, explain the actual state briefly. Do not claim success, retry indefinitely or change other connected accounts.
4. Setup does not start monitoring or alter a workout. If asked to shorten a workout later, use up-to-date progress, preserve all recorded sets and submit only an explicitly requested pending suggestion. Confirmation stays in Boji.
