import { useId } from "react";

function phase(progress: number, start: number, end: number) {
  return Math.min(1, Math.max(0, (progress - start) / (end - start)));
}

export function TomatoGrowth({ progress, timerText }: { progress: number; timerText: string }) {
  const gradient = useId();
  const stem = phase(progress, 0, 0.62);
  const lowerLeaves = phase(progress, 0.11, 0.37);
  const upperLeaves = phase(progress, 0.35, 0.64);
  const blossom = phase(progress, 0.49, 0.61) * (1 - phase(progress, 0.67, 0.79));
  const fruit = phase(progress, 0.62, 0.97);
  const ripe = phase(progress, 0.73, 1);
  const tomatoColor = `hsl(${108 - 101 * ripe} ${49 + 30 * ripe}% ${43 + 8 * ripe}%)`;
  const stage = progress < 0.2 ? "Росток"
    : progress < 0.51 ? "Растение"
    : progress < 0.66 ? "Цветение"
    : progress < 1 ? "Помидор созревает"
    : "Помидор созрел";
  const scale = (x: number, y: number, amount: number) => ({
    transformOrigin: `${x}px ${y}px`,
    transform: `scale(${amount})`,
  });

  return (
    <div
      className="tomato-growth"
      role="progressbar"
      aria-label="Рост помидора"
      aria-valuenow={Math.round(progress * 100)}
      aria-valuetext={`${stage}. Осталось ${timerText}`}
    >
      <svg viewBox="0 0 220 210" aria-hidden="true" focusable="false">
        <defs>
          <linearGradient id={gradient} x2="0.8" y2="1">
            <stop stopColor="#e9a47e" />
            <stop offset="1" stopColor="#a74d38" />
          </linearGradient>
        </defs>
        <circle cx="110" cy="106" r="79" fill="#eabb78" opacity=".14" />
        <circle cx="110" cy="106" r="65" fill="none" stroke="#eabb78" opacity=".25" />
        <ellipse cx="110" cy="192" rx="63" ry="7" fill="#382518" opacity=".16" />
        <path
          className="tomato-growth__stem"
          d="M110 158 C107 133 119 111 111 82 C107 68 101 55 107 34"
          pathLength="1"
          strokeDasharray="1"
          style={{ strokeDashoffset: 0.88 * (1 - stem) }}
          fill="none"
          stroke="#38834c"
          strokeWidth="5"
          strokeLinecap="round"
        />
        <g className="tomato-growth__part" style={scale(110, 147, 1 - lowerLeaves * 0.7)} fill="#70a64d">
          <path d="M110 148 Q104 130 88 135 Q94 149 110 148Z" />
          <path d="M111 147 Q116 130 131 136 Q124 149 111 147Z" />
        </g>
        <g className="tomato-growth__part" style={scale(111, 121, lowerLeaves)}>
          <path d="M112 125 Q96 105 74 99 M111 127 Q131 109 155 108" fill="none" stroke="#38834c" strokeWidth="3" />
          <path d="M104 116 Q71 120 62 91 Q88 88 104 116Z" fill="#528d47" />
          <path d="M120 119 Q132 91 166 100 Q152 126 120 119Z" fill="#70a64d" />
          <path d="M68 94 Q90 101 104 116 M160 102 Q138 106 120 119" fill="none" stroke="#a9c46b" strokeWidth="1.5" />
        </g>
        <g className="tomato-growth__part" style={scale(108, 77, upperLeaves)}>
          <path d="M110 82 Q94 68 80 66 M109 77 Q125 59 141 56" fill="none" stroke="#38834c" strokeWidth="3" />
          <path d="M102 77 Q76 82 66 58 Q89 53 102 77Z" fill="#70a64d" />
          <path d="M115 70 Q123 46 151 47 Q141 73 115 70Z" fill="#528d47" />
        </g>
        <g className="tomato-growth__part" style={scale(134, 83, blossom)}>
          <path d="M110 70 Q123 72 134 83" fill="none" stroke="#38834c" strokeWidth="3" />
          <path d="M134 72l3 7 8-2-5 7 5 6-8-1-3 7-3-7-8 1 5-6-5-7 8 2Z" fill="#f3c45d" />
          <circle cx="134" cy="84" r="4" fill="#b4772c" />
        </g>
        <g className="tomato-growth__part" style={scale(134, 84, fruit)}>
          <path d="M110 70 Q123 72 134 87" fill="none" stroke="#38834c" strokeWidth="3" />
          <path
            className="tomato-growth__fruit"
            style={{ fill: tomatoColor }}
            d="M134 84 C118 77 103 88 104 103 C105 121 118 132 134 132 C150 132 163 120 164 103 C165 88 149 77 134 84Z"
          />
          <path d="M111 104 Q110 92 121 90" fill="none" stroke="#fff1d2" strokeWidth="4" opacity=".4" strokeLinecap="round" />
          <path d="M134 85l-13-5 7 9-9 5 13-2 7 7-1-9 10-7-12 2-1-7Z" fill="#347746" />
        </g>
        <path d="M70 154h80l-9 32q-1 5-7 5H86q-6 0-7-5Z" fill={`url(#${gradient})`} />
        <rect x="65" y="152" width="90" height="10" rx="4" fill="#cb795c" />
        <path d="M76 153h68" stroke="#61402a" strokeWidth="3" strokeLinecap="round" />
      </svg>
      <span className="tomato-growth__stage" aria-hidden="true">{stage}</span>
      <div className="tomato-growth__progress" aria-hidden="true">
        <div className="tomato-growth__time-row">
          <span>Осталось</span>
          <strong>{timerText}</strong>
        </div>
        <div className="tomato-growth__track">
          <span style={{ width: `${(1 - progress) * 100}%` }} />
        </div>
      </div>
    </div>
  );
}
