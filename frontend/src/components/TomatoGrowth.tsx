import { useId } from "react";

function phase(progress: number, start: number, end: number) {
  return Math.min(1, Math.max(0, (progress - start) / (end - start)));
}

export function TomatoGrowth({ progress, timerText }: { progress: number; timerText: string }) {
  const gradient = useId();
  const stem = phase(progress, 0, 0.56);
  const lowerLeaves = phase(progress, 0.08, 0.31);
  const upperLeaves = phase(progress, 0.27, 0.5);
  const flowerBloom = phase(progress, 0.4, 0.52) * (1 - phase(progress, 0.57, 0.72));
  const fruitGrowth = phase(progress, 0.52, 0.9);
  const fruitBranch = Math.max(phase(progress, 0.3, 0.43), fruitGrowth);
  const ripe = phase(progress, 0.68, 1);
  const tomatoColor = `hsl(${108 - 101 * ripe} ${49 + 30 * ripe}% ${43 + 8 * ripe}%)`;
  const stage = progress < 0.17 ? "Росток"
    : progress < 0.42 ? "Растение"
    : progress < 0.62 ? "Цветение"
    : progress < 1 ? "Помидор созревает"
    : "Помидор созрел";
  const scale = (x: number, y: number, amount: number) => ({
    transformOrigin: `${x}px ${y}px`,
    transform: `scale(${amount})`,
  });

  return (
    <div className="tomato-growth" aria-label={`${stage}. Осталось ${timerText}`}>
      <svg viewBox="0 0 220 210" aria-hidden="true" focusable="false">
        <defs>
          <linearGradient id={gradient} x2="0.8" y2="1">
            <stop stopColor="#e9a47e" />
            <stop offset="1" stopColor="#a74d38" />
          </linearGradient>
        </defs>
        <circle cx="110" cy="105" r="78" fill="#eabb78" opacity=".1" />
        <ellipse cx="110" cy="190" rx="59" ry="7" fill="#382518" opacity=".16" />
        <path
          d="M110 158 C108 139 115 126 111 107 C108 91 109 76 111 58"
          pathLength="1"
          strokeDasharray="1"
          style={{ strokeDashoffset: 1 - stem }}
          fill="none"
          stroke="#38834c"
          strokeWidth="5"
          strokeLinecap="round"
          className="tomato-growth__stem"
        />
        <g style={scale(110, 145, lowerLeaves)} className="tomato-growth__part">
          <path d="M110 145 Q101 126 82 130 Q91 146 110 145Z" fill="#70a64d" />
          <path d="M111 144 Q119 125 139 131 Q130 146 111 144Z" fill="#528d47" />
        </g>
        <g style={scale(111, 111, upperLeaves)} className="tomato-growth__part">
          <path d="M110 119 Q92 102 73 104 Q84 123 110 119Z" fill="#528d47" />
          <path d="M111 119 Q127 98 151 101 Q141 124 111 119Z" fill="#70a64d" />
          <path d="M108 119 Q99 95 108 83 Q120 100 108 119Z" fill="#609849" />
        </g>
        <path
          d="M110 96 Q124 92 137 91"
          fill="none"
          stroke="#38834c"
          strokeWidth="3"
          strokeLinecap="round"
          className="tomato-growth__branch"
          style={{ opacity: fruitBranch }}
        />
        <g
          className="tomato-growth__flower"
          style={{ ...scale(138, 91, Math.max(0.04, 1 - fruitGrowth * 0.96)), opacity: flowerBloom }}
        >
          <path d="M138 78 Q132 82 136 88 Q128 89 131 95 Q135 99 139 94 Q144 100 148 95 Q150 90 144 88 Q148 82 143 79 Q140 77 138 78Z" fill="#f3c45d" />
          <circle cx="139" cy="89" r="3.5" fill="#b4772c" />
        </g>
        <g
          className="tomato-growth__fruit-group"
          style={{ ...scale(138, 91, Math.max(0.025, fruitGrowth)), opacity: fruitGrowth }}
        >
          <path
            className="tomato-growth__fruit"
            style={{ fill: tomatoColor }}
            d="M138 88 C129 81 117 88 117 101 C117 117 126 132 138 132 C151 132 160 117 159 101 C159 88 147 81 138 88Z"
          />
          <path d="M138 88 L131 81 L137 83 L140 76 L143 84 L151 82 L145 89 L149 94 L140 91 L134 96 L135 90 L127 88Z" fill="#347746" />
          <path d="M124 104 Q124 94 132 92" fill="none" stroke="#fff1d2" strokeWidth="3" opacity=".38" strokeLinecap="round" />
        </g>
        <path d="M70 154h80l-9 32q-1 5-7 5H86q-6 0-7-5Z" fill={`url(#${gradient})`} />
        <rect x="65" y="152" width="90" height="10" rx="4" fill="#cb795c" />
        <path d="M76 153h68" stroke="#61402a" strokeWidth="3" strokeLinecap="round" />
      </svg>
      <span className="tomato-growth__stage" aria-hidden="true">{stage}</span>
      <div className="tomato-growth__progress" role="group" aria-label={`До конца интервала ${timerText}`}>
        <div className="tomato-growth__time-row">
          <span>Осталось</span>
          <strong aria-live="off">{timerText}</strong>
        </div>
        <div
          className="tomato-growth__track"
          role="progressbar"
          aria-label="Оставшееся время интервала"
          aria-valuemin={0}
          aria-valuemax={100}
          aria-valuenow={Math.round((1 - progress) * 100)}
        >
          <span style={{ width: `${(1 - progress) * 100}%` }} />
        </div>
      </div>
    </div>
  );
}
