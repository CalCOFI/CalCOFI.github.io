---
layout: default
title: How we use generative AI
permalink: /ai-use/
description: Where generative AI is used in building CalCOFI.io, where it is not, and who is responsible for its content.
---
<div class="cc-container ai-use">
<h1>How we use generative AI</h1>

<p>CalCOFI.io is built by a small team working with an AI assistant (Claude, by Anthropic). This page says where it is used, where it is not, and who is responsible for its content.</p>

<h2>Where AI is used</h2>
<ul>
  <li><strong>Code.</strong> Most of the code behind this site, the Explorer, the Query Builder and the pipeline that assembles each database release is written with the assistant and reviewed by the team.</li>
  <li><strong>Written content.</strong> It drafts documentation, release notes and some of the text on these pages, such as a dataset's plain name and short description. A drafted description stays a draft until its data provider has reviewed it.</li>
  <li><strong>Quality control checks.</strong> It helps write the tests each release must pass, and helps find and report problems in incoming files.</li>
</ul>

<h2>Where it is not</h2>
<ul>
  <li><strong>No AI-generated data.</strong> No measurement, count or species identification is made, filled in or changed by AI. Every value comes from the files the data providers publish.</li>
  <li><strong>No hidden transformations.</strong> Every step from a provider's file to a release is code you can read, in the <a href="https://github.com/CalCOFI/workflows">workflows repository</a>. A derived value, such as mixed-layer depth, is computed by a published method named beside it.</li>
  <li><strong>No AI-generated answers.</strong> No chatbot answers for the data. Charts, maps and downloads are drawn from the release by ordinary code.</li>
</ul>

<h2>Human review &amp; accountability</h2>
<p>AI is part of our development process, not a substitute for human judgment or accountability. The CalCOFI.io team is responsible for reviewing and verifying the work, deciding what is published, and addressing problems when they arise. We do not treat AI-generated output as authoritative or publish it simply because an AI assistant produced it. Data providers remain the authority on their own data, including its interpretation and provenance. Changes developed with AI assistance are marked as co-authored in the public history of each <a href="https://github.com/CalCOFI">CalCOFI repository</a>, and each database release documents its changes in the <a href="https://storage.calcofi.io/calcofi-db/ducklake/releases/RELEASES.html">release notes</a>.</p>

<p>If you spot a mistake or have a question, please write to <a href="mailto:{{ site.contact_email | escape }}">{{ site.contact_email | escape }}</a>. We welcome feedback and take responsibility for addressing issues.</p>
</div>
